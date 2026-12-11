require "active_support/core_ext/string"

describe JsonMatchers, "#match_json_schema" do
  it "fails with an invalid JSON schema" do
    schema = create(:schema, :invalid)

    json = build(:response)

    expect {
      expect(json).to match_json_schema(schema)
    }.to raise_error(JsonMatchers::InvalidSchemaError)
  end

  it "fails with a JSON document that is not a valid JSON schema" do
    schema = create(:schema, json: { "type": 5 })

    json = build(:response)

    expect {
      expect(json).to match_json_schema(schema)
    }.to raise_error(JsonMatchers::InvalidSchemaError)
  end

  it "does not fail with an empty JSON body" do
    schema = create(:schema, {})

    json = build(:response, {})

    expect(json).to match_json_schema(schema)
  end

  it "supports asserting with the match_response_schema alias" do
    schema = create(:schema, :location)

    json = build(:response, :invalid_location)

    expect(json).not_to match_response_schema(schema)
  end

  it "supports refuting with the match_response_schema alias" do
    schema = create(:schema, :location)

    json = build(:response, :invalid_location)

    expect(json).not_to match_response_schema(schema)
  end

  it "fails when the body contains a property with the wrong type" do
    schema = create(:schema, :location)

    json = build(:response, :invalid_location)

    expect(json).not_to match_json_schema(schema)
  end

  it "fails when the body is missing a required property" do
    schema = create(:schema, :location)

    json = build(:response, {})

    expect(json).not_to match_json_schema(schema)
  end

  it "can reference a schema in a directory" do
    create(:schema, :location, name: "api/v1/schema")

    json = build(:response, :location)

    expect(json).to match_json_schema("api/v1/schema")
  end

  it "supports invalidating the referenced schema when using local references" do
    create(:schema, name: "post", json: {
      "$schema": "https://json-schema.org/draft-04/schema#",
      "id": "file:/post.json#",
      "definitions": {
        "attributes": {
          "type": "object",
          "required": [
            "id",
            "name",
          ],
          "properties": {
            "id": { "type": "string" },
            "name": { "type": "string" }
          }
        }
      },
      "type": "object",
      "required": [
        "id",
        "type",
        "attributes"
      ],
      "properties": {
        "id": { "type": "string" },
        "type": { "type": "string" },
        "attributes": {
          "$ref": "#/definitions/attributes",
        }
      }
    })
    posts_index = create(:schema, name: "posts/index", json: {
      "$schema": "https://json-schema.org/draft-04/schema#",
      "id": "file:/posts/index.json#",
      "type": "object",
      "required": [
        "data"
      ],
      "definitions": {
        "posts": {
          "type": "array",
          "items": {
            "$ref": "file:/post.json#"
          }
        }
      },
      "properties": {
        "data": {
          "$ref": "#/definitions/posts"
        }
      }
    })

    json = build(:response, {
      "data": [{
        "id": "1",
        "type": "Post",
        "attributes": {
          "id": 1,
          "name": "The Post's Name"
        }
      }]
    })

    expect(json).not_to match_json_schema(posts_index)
  end

  it "can reference a schema relatively" do
    create(:schema, name: "post", json: {
      "$schema": "https://json-schema.org/draft-04/schema#",
      "id": "file:/post.json#",
      "type": "object",
      "required": [
        "id",
        "type",
        "attributes"
      ],
      "properties": {
        "id": { "type": "string" },
        "type": { "type": "string" },
        "attributes": {
          "type": "object",
          "required": [
            "id",
            "name"
          ],
          "properties": {
            "id": { "type": "string" },
            "name": { "type": "string" },
            "user": {
              "type": "object",
              "required": [
                "id"
              ],
              "properties": {
                "id": { "type": "string" }
              }
            }
          }
        }
      }
    })
    posts_index = create(:schema, name: "posts/index", json: {
      "$schema": "https://json-schema.org/draft-04/schema#",
      "id": "file:/posts/index.json#",
      "type": "object",
      "required": [
        "data"
      ],
      "definitions": {
        "posts": {
          "type": "array",
          "items": {
            "$ref": "file:/post.json#"
          }
        }
      },
      "properties": {
        "data": {
          "$ref": "#/definitions/posts"
        }
      }
    })

    json = build(:response, {
      "data": [{
        "id": "1",
        "type": "Post",
        "attributes": {
          "id": "1",
          "name": "The Post's Name",
          "user": {
            "id": "1"
          }
        }
      }]
    })

    expect(json).to match_json_schema(posts_index)
  end

  it "validates against a schema that changed since a previous assertion" do
    schema = create(:schema, :location)
    json = build(:response, :location)

    expect(json).to match_json_schema(schema)

    create(:schema, name: schema.name, json: { "type": "array" })

    expect(json).not_to match_json_schema(schema)
  end

  it "resolves references to a schema declared after a previous assertion" do
    schema = create(:schema, name: "collection", json: {
      "id": "file:/collection.json#",
      "type": "array",
      "items": { "$ref": "file:/item.json#" },
    })
    json = [build(:response, :location).to_h]

    expect(json).not_to match_json_schema(schema)

    create(:schema, :location, name: "item")

    expect(json).to match_json_schema(schema)
  end

  it "validates against a schema whose references changed since a previous assertion" do
    create(:schema, :location, name: "item")
    first, second = ["first", "second"].map do |name|
      create(:schema, name: name, json: {
        "id": "file:/#{name}.json#",
        "type": "array",
        "items": { "$ref": "file:/item.json#" },
      })
    end
    json = [build(:response, :location).to_h]

    expect(json).to match_json_schema(first)

    create(:schema, name: "item", json: { "id": "file:/item.json#", "type": "string" })

    expect(json).not_to match_json_schema(second)
    expect(json).not_to match_json_schema(first)
  end

  it "resolves references to a schema added without changing its directory's modification time" do
    schema = create(:schema, name: "collection", json: {
      "id": "file:/collection.json#",
      "type": "array",
      "items": { "$ref": "file:/item.json#" },
    })
    json = [build(:response, :location).to_h]

    expect(json).not_to match_json_schema(schema)

    directory = File.expand_path(JsonMatchers.schema_root)
    unchanged = File.stat(directory)
    allow(File).to receive(:stat).and_call_original
    allow(File).to receive(:stat).with(directory).and_return(unchanged)
    create(:schema, :location, name: "item")

    expect(json).to match_json_schema(schema)
  end

  it "resolves references to an id declared by a nested schema" do
    create(:schema, name: "shared", json: {
      "id": "file:/shared.json#",
      "definitions": {
        "location": {
          "id": "file:/location.json#",
          "type": "object",
          "required": ["latitude"],
          "properties": { "latitude": { "type": "number" } },
        },
      },
    })
    schema = create(:schema, name: "places", json: {
      "id": "file:/places.json#",
      "type": "array",
      "items": { "$ref": "file:/location.json#" },
      "example": { "$ref": "not a valid URI :::" },
    })

    expect([{ "latitude": 1 }]).to match_json_schema(schema)
    expect([{ "latitude": "1" }]).not_to match_json_schema(schema)
  end

  it "does not parse documents without ids when resolving references to nested ids" do
    unrelated = create(:schema, name: "node_modules/package", json: { "name": "unrelated" })
    create(:schema, name: "shared", json: {
      "id": "file:/shared.json#",
      "definitions": {
        "location": { "id": "file:/location.json#", "type": "object" },
      },
    })
    schema = create(:schema, name: "places", json: {
      "id": "file:/places.json#",
      "type": "array",
      "items": { "$ref": "file:/location.json#" },
    })
    allow(JsonMatchers::Parser).to receive(:new).and_call_original

    expect([{}]).to match_json_schema(schema)
    expect([1]).not_to match_json_schema(schema)
    expect(JsonMatchers::Parser).not_to have_received(:new)
      .with(Pathname.new(File.expand_path(JsonMatchers.path_to_schema(unrelated.name).to_s)))
  end

  it "ignores other JSON documents in the schema root that are not schemas" do
    create(:schema, name: "fixtures/array", json: [1, 2, 3])
    create(:schema, name: "fixtures/invalid", json: { "type": 5 })
    create(:schema, :invalid, name: "fixtures/unparseable")
    schema = create(:schema, :location)

    json = build(:response, :location)

    expect(json).to match_json_schema(schema)
  end

  it "only reads the JSON documents that an assertion references" do
    unrelated = create(:schema, name: "node_modules/package", json: { "name": "unrelated" })
    create(:schema, :location, name: "item")
    schema = create(:schema, name: "collection", json: {
      "id": "file:/collection.json#",
      "type": "array",
      "items": { "$ref": "file:/item.json#" },
    })
    json = [build(:response, :location).to_h]
    allow(File).to receive(:read).and_call_original

    expect(json).to match_json_schema(schema)
    expect(File).not_to have_received(:read)
      .with(File.expand_path(JsonMatchers.path_to_schema(unrelated.name).to_s))
  end

  it "resolves references to a schema whose id does not match its path" do
    create(:schema, name: "geo", json: {
      "id": "https://json-schema.org/geo",
      "type": "object",
      "required": ["latitude"],
      "properties": { "latitude": { "type": "number" } },
    })
    schema = create(:schema, name: "places", json: {
      "id": "file:/places.json#",
      "type": "array",
      "items": { "$ref": "https://json-schema.org/geo#" },
    })

    expect([{ "latitude": 1 }]).to match_json_schema(schema)
    expect([{ "latitude": "1" }]).not_to match_json_schema(schema)
  end

  it "resolves references to the schema that declares the id, rather than its path" do
    create(:schema, name: "item", json: { "id": "file:/other.json#", "type": "string" })
    create(:schema, name: "nested/item", json: {
      "id": "file:/item.json#",
      "type": "object",
      "required": ["latitude"],
      "properties": { "latitude": { "type": "number" } },
    })
    schema = create(:schema, name: "places", json: {
      "id": "file:/places.json#",
      "type": "array",
      "items": { "$ref": "file:/item.json#" },
    })

    expect([{ "latitude": 1 }]).to match_json_schema(schema)
    expect(["1"]).not_to match_json_schema(schema)
  end

  context "when JsonMatchers.schema_glob is set" do
    around do |example|
      JsonMatchers.schema_glob = ["schemas/**/*.json", "shared/*.json"]
      example.run
    ensure
      JsonMatchers.schema_glob = nil
    end

    it "only reads the JSON documents it matches" do
      unrelated = create(:schema, name: "node_modules/package", json: { "id": "unrelated" })
      create(:schema, name: "shared/geo", json: {
        "id": "https://json-schema.org/geo",
        "type": "object",
        "required": ["latitude"],
        "properties": { "latitude": { "type": "number" } },
      })
      schema = create(:schema, name: "schemas/places", json: {
        "id": "file:/schemas/places.json#",
        "type": "array",
        "items": { "$ref": "https://json-schema.org/geo#" },
      })
      allow(File).to receive(:read).and_call_original

      expect([{ "latitude": 1 }]).to match_json_schema(schema)
      expect([{ "latitude": "1" }]).not_to match_json_schema(schema)
      expect(File).not_to have_received(:read)
        .with(File.expand_path(JsonMatchers.path_to_schema(unrelated.name).to_s))
    end

    it "does not resolve references to documents it doesn't match" do
      item = create(:schema, :location, name: "other/item")
      schema = create(:schema, name: "schemas/places", json: {
        "id": "file:/schemas/places.json#",
        "type": "array",
        "items": { "$ref": "file:/other/item.json#" },
      })
      json = build(:response, :location)

      expect([json.to_h]).not_to match_json_schema(schema)
      expect(json).to match_json_schema(item)
    end
  end

  context "when passed a Hash" do
    it "validates that the schema matches" do
      schema = create(:schema, :location)

      json = build(:response, :location)
      json_as_hash = json.to_h

      expect(json_as_hash).to match_json_schema(schema)
    end

    it "fails with message when negated" do
      schema = create(:schema, :location)

      json = build(:response, :invalid_location)
      json_as_hash = json.to_h

      expect {
        expect(json_as_hash).to match_json_schema(schema)
      }.to raise_error_containing(schema)
    end
  end

  context "when passed a Array" do
    it "validates a root-level Array in the JSON" do
      schema = create(:schema, :array_of, :locations)

      json = build(:response, :location)
      json_as_array = [json.to_h]

      expect(json_as_array).to match_json_schema(schema)
    end

    it "refutes a root-level Array in the JSON" do
      schema = create(:schema, :array_of, :locations)

      json = build(:response, :invalid_location)
      json_as_array = [json.to_h]

      expect(json_as_array).not_to match_json_schema(schema)
    end

    it "fails with message when negated" do
      schema = create(:schema, :array_of, :location)

      json = build(:response, :invalid_location)
      json_as_array = [json.to_h]

      expect {
        expect(json_as_array).to match_json_schema(schema)
      }.to raise_error_containing(schema)
    end
  end

  context "when JSON is a string" do
    it "validates that the schema matches" do
      schema = create(:schema, :location)

      json = build(:response, :location)
      json_as_string = json.to_json

      expect(json_as_string).to match_json_schema(schema)
    end

    it "fails with message when negated" do
      schema = create(:schema, :location)

      json = build(:response, :invalid_location)
      json_as_string = json.to_json

      expect {
        expect(json_as_string).to match_json_schema(schema)
      }.to raise_error_containing(schema)
    end
  end

  it "fails when the body contains a property with the wrong type" do
    schema = create(:schema, :location)

    json = build(:response, :invalid_location)

    expect(json).not_to match_json_schema(schema)
  end

  describe "the failure message" do
    it "contains the body" do
      schema = create(:schema, :location)

      json = build(:response, :invalid_location)

      expect {
        expect(json).to match_json_schema(schema)
      }.to raise_error_containing(json)
    end

    it "contains the schema" do
      schema = create(:schema, :location)

      json = build(:response, :invalid_location)

      expect {
        expect(json).to match_json_schema(schema)
      }.to raise_error_containing(schema)
    end

    it "when negated, contains the body" do
      schema = create(:schema, :location)

      json = build(:response, :location)

      expect {
        expect(json).not_to match_json_schema(schema)
      }.to raise_error_containing(json)
    end

    it "when negated, contains the schema" do
      schema = create(:schema, :location)

      json = build(:response, :location)

      expect {
        expect(json).not_to match_json_schema(schema)
      }.to raise_error_containing(schema)
    end
  end

  it "validates against a schema that uses $ref" do
    schema = create(:schema, :referencing_locations)

    json = build(:response, :location)
    json_as_array = [json.to_h]

    expect(json_as_array).to match_json_schema(schema)
  end

  it "fails against a schema that uses $ref" do
    schema = create(:schema, :referencing_locations)

    json = build(:response, :invalid_location)
    json_as_array = [json.to_h]

    expect(json_as_array).not_to match_json_schema(schema)
  end

  it "validates against a schema that uses nested $refs" do
    items = create(:schema, :referencing_locations)
    schema = create(:schema, :referencing_locations, items: items)

    json = build(:response, :location)
    json_as_array = [[json.to_h]]

    expect(json_as_array).to match_json_schema(schema)
  end

  it "fails against a schema that uses nested $refs" do
    items = create(:schema, :referencing_locations)
    schema = create(:schema, :referencing_locations, items: items)

    json = build(:response, :invalid_location)
    json_as_array = [[json.to_h]]

    expect(json_as_array).not_to match_json_schema(schema)
  end

  it "validates against a schema referencing with 'definitions'" do
    schema = create(:schema, :referencing_definitions)

    json = build(:response, :location)
    json_as_hash = { "locations" => [json] }

    expect(json_as_hash).to match_json_schema(schema)
  end

  it "fails against a schema referencing with 'definitions'" do
    schema = create(:schema, :referencing_definitions)

    json = build(:response, :invalid_location)
    json_as_hash = { "locations" => [json] }

    expect(json_as_hash).not_to match_json_schema(schema)
  end

  def raise_error_containing(schema_or_body)
    raise_error do |error|
      sanitized_message = error.message.squish
      json = JSON.pretty_generate(schema_or_body.to_h)
      error_message = json.squish

      expect(sanitized_message).to include(error_message)
    end
  end
end
