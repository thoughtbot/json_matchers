describe JsonMatchers::Adapters do
  def documents(adapter, references)
    references.map do |data|
      uri = JsonMatchers::Identifiers.declared_uri(data)

      JsonMatchers::SchemaCache::Document.
        new(nil, nil, uri, data, adapter.parse(data))
    end
  end

  def validate(adapter, data, json, references: [])
    schema = adapter.parse(data)
    registry = adapter.registry(documents(adapter, references))
    validator = adapter.build(schema, registry)

    adapter.validate(validator, json)
  end

  def location
    {
      "id" => "file:/location.json#",
      "type" => "object",
      "required" => ["latitude"],
      "properties" => { "latitude" => { "type" => "number" } },
    }
  end

  def items(uri)
    { "type" => "array", "items" => { "$ref" => uri } }
  end

  def validate_against_dollar_id(adapter)
    geo = location.reject { |key, _| key == "id" }.
      merge("$id" => "https://example.com/geo")
    data = items("https://example.com/geo#")

    validate(adapter, data, [{ "latitude" => "1" }], references: [geo])
  end

  # Adapters that resolve references lazily report unresolvable references
  # as validation errors.
  def unresolvable_reference!(errors)
    raise JsonMatchers::UnresolvableReferenceError, errors.first if errors.any?
  end

  shared_examples "an adapter" do |name, supports_dollar_id: true|
    subject(:adapter) { JsonMatchers::Adapters.resolve(name) }

    it "is named after the gem it adapts" do
      expect(adapter.name).to eq(name)
    end

    it "raises InvalidSchemaError for a document that is not a schema" do
      [{ "type" => 5 }, [1, 2, 3], "schema"].each do |data|
        expect { adapter.parse(data) }.
          to raise_error(JsonMatchers::InvalidSchemaError)
      end
    end

    it "accepts meta-schemas declared with https" do
      data = location.
        merge("$schema" => "https://json-schema.org/draft-04/schema#")

      expect(validate(adapter, data, { "latitude" => 1 })).to eq([])
    end

    it "returns no errors for valid JSON" do
      expect(validate(adapter, location, { "latitude" => 1 })).to eq([])
    end

    it "describes why JSON is invalid" do
      errors = validate(adapter, location, { "latitude" => "1" })

      expect(errors).not_to be_empty
      expect(errors).to all(be_a(String).and(include("latitude")))
    end

    it "resolves references against the registry" do
      data = items("file:/location.json#")

      expect(validate(adapter, data, [{ "latitude" => 1 }],
                      references: [location])).to eq([])
      expect(validate(adapter, data, [{ "latitude" => "1" }],
                      references: [location])).not_to be_empty
    end

    it "resolves references to ids declared by nested schemas" do
      shared = {
        "id" => "file:/shared.json#",
        "definitions" => { "location" => location },
      }
      data = items("file:/location.json#")

      expect(validate(adapter, data, [{ "latitude" => 1 }],
                      references: [shared])).to eq([])
      expect(validate(adapter, data, [{ "latitude" => "1" }],
                      references: [shared])).not_to be_empty
    end

    if supports_dollar_id
      it "resolves references to ids declared with $id" do
        expect(validate_against_dollar_id(adapter)).not_to be_empty
      end
    else
      it "does not resolve references to ids declared with $id" do
        expect { validate_against_dollar_id(adapter) }.
          to raise_error(JsonMatchers::UnresolvableReferenceError)
      end
    end

    it "does not resolve references to schemas outside of the registry" do
      data = items("https://example.com/elsewhere.json#")

      expect { unresolvable_reference!(validate(adapter, data, [1])) }.
        to raise_error(JsonMatchers::UnresolvableReferenceError)
    end
  end

  # `json_schema` only implements draft-04, which declares ids with `id`.
  it_behaves_like "an adapter", "json_schema", supports_dollar_id: false
  it_behaves_like "an adapter", "json-schema"
  it_behaves_like "an adapter", "json_schemer"

  describe "draft support" do
    def valid?(name, data, json)
      validate(JsonMatchers::Adapters.resolve(name), data, json).empty?
    end

    def draft(meta_schema, schema)
      schema.merge("$schema" => meta_schema)
    end

    let(:draft6) { "http://json-schema.org/draft-06/schema#" }
    let(:draft7) { "http://json-schema.org/draft-07/schema#" }
    let(:draft202012) { "https://json-schema.org/draft/2020-12/schema" }

    it "json_schema only implements draft-04" do
      expect(valid?("json_schema", { "const" => 1 }, 2)).to be(true)
      expect { valid?("json_schema", { "exclusiveMaximum" => 5 }, 7) }.
        to raise_error(JsonMatchers::InvalidSchemaError)
    end

    it "json-schema implements some of draft-06" do
      const = draft(draft6, "const" => 1)
      exclusive_maximum = draft(draft6, "exclusiveMaximum" => 5)

      expect(valid?("json-schema", const, 2)).to be(false)
      expect(valid?("json-schema", exclusive_maximum, 7)).to be(true)
      expect { valid?("json-schema", draft(draft7, {}), 1) }.
        to raise_error(JsonMatchers::InvalidSchemaError)
    end

    it "json_schemer implements drafts through 2020-12" do
      [draft6, draft7, draft202012].each do |meta_schema|
        const = draft(meta_schema, "const" => 1)
        exclusive_maximum = draft(meta_schema, "exclusiveMaximum" => 5)

        expect(valid?("json_schemer", const, 2)).to be(false)
        expect(valid?("json_schemer", exclusive_maximum, 7)).to be(false)
      end
    end

    it "json_schemer validates schemas without $schema against draft-04" do
      expect { valid?("json_schemer", { "exclusiveMaximum" => 5 }, 7) }.
        to raise_error(JsonMatchers::InvalidSchemaError)

      adapter = JsonMatchers::Adapters.resolve(:json_schemer).class.
        new(meta_schema: draft202012)

      expect(validate(adapter, { "exclusiveMaximum" => 5 }, 7)).
        not_to be_empty
    end
  end

  describe "the json-schema adapter" do
    it "leaves json-schema's global schema cache as it found it" do
      adapter = JsonMatchers::Adapters.resolve("json-schema")
      cached = JSON::Schema.new({ "type" => "string" },
                                JSON::Util::URI.parse("https://example.com/s"))
      JSON::Validator.add_schema(cached)

      validate(adapter, items("file:/location.json#"), [{ "latitude" => 1 }],
               references: [location])

      expect(JSON::Validator.schemas.values).to eq([cached])
    ensure
      JSON::Validator.clear_cache
    end
  end

  describe ".resolve" do
    it "resolves the name of an adapter as a String or Symbol" do
      expect(described_class.resolve(:json_schema).class.name).
        to eq("JsonMatchers::Adapters::JsonSchema")
      expect(described_class.resolve("json-schema").class.name).
        to eq("JsonMatchers::Adapters::JsonValidator")
      expect(described_class.resolve(:json_schemer).class.name).
        to eq("JsonMatchers::Adapters::JsonSchemer")
    end

    it "returns an adapter instance as-is" do
      adapter = described_class.resolve(:json_schemer)

      expect(described_class.resolve(adapter)).to be(adapter)
    end

    it "raises for an unknown name" do
      expect { described_class.resolve(:unknown) }.to raise_error(
        JsonMatchers::Adapters::UnknownAdapterError,
        /json_schema, json-schema, json_schemer/,
      )
    end
  end

  describe "an adapter whose gem is missing" do
    it "explains how to add the gem" do
      adapter_class = Class.new(JsonMatchers::Adapters::Base) do
        def self.gem_name
          "json_matchers_missing_gem"
        end
      end

      expect { adapter_class.new }.to raise_error(
        LoadError,
        /Add `gem "json_matchers_missing_gem"` to your Gemfile/,
      )
    end
  end

  describe "JsonMatchers.adapter" do
    around do |example|
      original = JsonMatchers.adapter
      example.run
    ensure
      JsonMatchers.adapter = original
    end

    it "starts over with a new schema cache when the adapter changes" do
      cache = JsonMatchers.schema_cache

      JsonMatchers.adapter = described_class.resolve(:json_schemer)

      expect(JsonMatchers.schema_cache).not_to be(cache)
      expect(JsonMatchers.schema_cache.adapter).to be(JsonMatchers.adapter)
    end

    it "validates with any object that implements the adapter interface" do
      JsonMatchers.adapter = enum_adapter.new
      schema = create(:schema, json: { "enum": ["a", "b"] })

      expect("a".to_json).to match_json_schema(schema)
      expect("c".to_json).not_to match_json_schema(schema)
      expect {
        expect("c".to_json).to match_json_schema(schema)
      }.to raise_error(RSpec::Expectations::ExpectationNotMetError,
                       /"c" is not allowed/)
    end

    # Only validates `enum`, to show that an adapter doesn't need to inherit
    # from JsonMatchers::Adapters::Base.
    def enum_adapter
      Class.new do
        def parse(data)
          data.fetch("enum") { raise JsonMatchers::InvalidSchemaError }
        end

        def registry(_documents); end

        def build(values, _registry)
          values
        end

        def validate(values, json)
          values.include?(json) ? [] : ["#{json.inspect} is not allowed"]
        end
      end
    end
  end
end
