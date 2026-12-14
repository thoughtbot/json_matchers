require_relative "../../test_helper"
require "active_support/core_ext/string"
require "minitest/mock"

class AssertResponseMatchesSchemaTest < JsonMatchers::TestCase
  test "fails with an invalid JSON schema" do
    schema = create(:schema, :invalid)

    json = build(:response)

    assert_raises JsonMatchers::InvalidSchemaError do
      assert_matches_json_schema(json, schema)
    end
  end

  test "fails with a JSON document that is not a valid JSON schema" do
    schema = create(:schema, json: { "type": 5 })

    json = build(:response)

    assert_raises JsonMatchers::InvalidSchemaError do
      assert_matches_json_schema(json, schema)
    end
  end

  test "does not fail with an empty JSON body" do
    schema = create(:schema, {})

    json = build(:response, {})

    assert_matches_json_schema(json, schema)
  end

  test "fails when the body contains a property with the wrong type" do
    schema = create(:schema, :location)

    json = build(:response, :invalid_location)

    refute_matches_json_schema(json, schema)
  end

  test "fails when the body is missing a required property" do
    schema = create(:schema, :location)

    json = build(:response, {})

    refute_matches_json_schema(json, schema)
  end

  test "can reference a schema in a directory" do
    create(:schema, :location, name: "api/v1/schema")

    json = build(:response, :location)

    assert_matches_json_schema(json, "api/v1/schema")
  end

  test "supports invalidating the referenced schema when using local references" do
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

    refute_matches_json_schema(json, posts_index)
  end

  test "can reference a schema relatively" do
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

    assert_matches_json_schema(json, posts_index)
  end

  test "validates against a schema that changed since a previous assertion" do
    schema = create(:schema, :location)
    json = build(:response, :location)

    assert_matches_json_schema(json, schema)

    create(:schema, name: schema.name, json: { "type": "array" })

    refute_matches_json_schema(json, schema)
  end

  test "resolves references to a schema declared after a previous assertion" do
    schema = create(:schema, name: "collection", json: {
      "id": "file:/collection.json#",
      "type": "array",
      "items": { "$ref": "file:/item.json#" },
    })
    json = [build(:response, :location).to_h]

    refute_matches_json_schema(json, schema)

    create(:schema, :location, name: "item")

    assert_matches_json_schema(json, schema)
  end

  test "validates against a schema whose references changed since a previous assertion" do
    create(:schema, :location, name: "item")
    first, second = ["first", "second"].map do |name|
      create(:schema, name: name, json: {
        "id": "file:/#{name}.json#",
        "type": "array",
        "items": { "$ref": "file:/item.json#" },
      })
    end
    json = [build(:response, :location).to_h]

    assert_matches_json_schema(json, first)

    create(:schema, name: "item", json: { "id": "file:/item.json#", "type": "string" })

    refute_matches_json_schema(json, second)
    refute_matches_json_schema(json, first)
  end

  test "resolves references to a schema added without changing its directory's modification time" do
    schema = create(:schema, name: "collection", json: {
      "id": "file:/collection.json#",
      "type": "array",
      "items": { "$ref": "file:/item.json#" },
    })
    json = [build(:response, :location).to_h]

    refute_matches_json_schema(json, schema)

    directory = File.expand_path(JsonMatchers.schema_root)
    unchanged = File.stat(directory)
    stat = File.method(:stat)
    create(:schema, :location, name: "item")

    File.stub(:stat, ->(path) { path == directory ? unchanged : stat.call(path) }) do
      assert_matches_json_schema(json, schema)
    end
  end

  test "resolves references to an id declared by a nested schema" do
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

    assert_matches_json_schema([{ "latitude": 1 }], schema)
    refute_matches_json_schema([{ "latitude": "1" }], schema)
  end

  test "skips documents without ids when resolving references to nested ids" do
    unrelated = create(:schema, name: "node_modules/package", json: {
      "name": "unrelated",
    })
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
    parser = JsonMatchers::Parser.method(:new)
    paths = []

    record = lambda do |path|
      paths << path.to_s
      parser.call(path)
    end

    JsonMatchers::Parser.stub(:new, record) do
      assert_matches_json_schema([{}], schema)
      refute_matches_json_schema([1], schema)
    end

    refute_includes paths, expanded_path_to_schema(unrelated.name)
  end

  test "ignores other JSON documents in the schema root that are not schemas" do
    create(:schema, name: "fixtures/array", json: [1, 2, 3])
    create(:schema, name: "fixtures/invalid", json: { "type": 5 })
    create(:schema, :invalid, name: "fixtures/unparseable")
    schema = create(:schema, :location)

    json = build(:response, :location)

    assert_matches_json_schema(json, schema)
  end

  test "only reads the JSON documents that an assertion references" do
    unrelated = create(:schema, name: "node_modules/package", json: {
      "name": "unrelated",
    })
    create(:schema, :location, name: "item")
    schema = create(:schema, name: "collection", json: {
      "id": "file:/collection.json#",
      "type": "array",
      "items": { "$ref": "file:/item.json#" },
    })
    json = [build(:response, :location).to_h]
    read = File.method(:read)
    paths = []

    record = lambda do |path, *args|
      paths << path.to_s
      read.call(path, *args)
    end

    File.stub(:read, record) do
      assert_matches_json_schema(json, schema)
    end

    refute_includes paths, expanded_path_to_schema(unrelated.name)
  end

  test "only reads the JSON documents that JsonMatchers.schema_glob matches" do
    unrelated = create(:schema, name: "node_modules/package", json: {
      "id": "unrelated",
    })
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
    read = File.method(:read)
    paths = []
    record = lambda do |path, *args|
      paths << path.to_s
      read.call(path, *args)
    end

    with_schema_glob(["schemas/**/*.json", "shared/*.json"]) do
      File.stub(:read, record) do
        assert_matches_json_schema([{ "latitude": 1 }], schema)
        refute_matches_json_schema([{ "latitude": "1" }], schema)
      end
    end

    refute_includes paths, expanded_path_to_schema(unrelated.name)
  end

  test "does not resolve references to documents outside schema_glob" do
    item = create(:schema, :location, name: "other/item")
    schema = create(:schema, name: "schemas/places", json: {
      "id": "file:/schemas/places.json#",
      "type": "array",
      "items": { "$ref": "file:/other/item.json#" },
    })
    json = build(:response, :location)

    with_schema_glob("schemas/**/*.json") do
      refute_matches_json_schema([json.to_h], schema)
      assert_matches_json_schema(json, item)
    end
  end

  test "resolves references to a schema whose id does not match its path" do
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

    assert_matches_json_schema([{ "latitude": 1 }], schema)
    refute_matches_json_schema([{ "latitude": "1" }], schema)
  end

  test "resolves references to the schema that declares the id" do
    create(:schema, name: "item", json: {
      "id": "file:/other.json#",
      "type": "string",
    })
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

    assert_matches_json_schema([{ "latitude": 1 }], schema)
    refute_matches_json_schema(["1"], schema)
  end

  test "when passed a Hash, validates that the schema matches" do
    schema = create(:schema, :location)

    json = build(:response, :location)
    json_as_hash = json.to_h

    assert_matches_json_schema(json_as_hash, schema)
  end

  test "when passed a Hash, fails with message when negated" do
    schema = create(:schema, :location)

    json = build(:response, :invalid_location)
    json_as_hash = json.to_h

    assert_raises_error_containing(schema) do
      assert_matches_json_schema(json_as_hash, schema)
    end
  end

  test "when passed a Array, validates a root-level Array in the JSON" do
    schema = create(:schema, :array_of, :locations)

    json = build(:response, :location)
    json_as_array = [json.to_h]

    assert_matches_json_schema(json_as_array, schema)
  end

  test "when passed a Array, refutes a root-level Array in the JSON" do
    schema = create(:schema, :array_of, :locations)

    json = build(:response, :invalid_location)
    json_as_array = [json.to_h]

    refute_matches_json_schema(json_as_array, schema)
  end

  test "when passed a Array, fails with message when negated" do
    schema = create(:schema, :array_of, :location)

    json = build(:response, :invalid_location)
    json_as_array = [json.to_h]

    assert_raises_error_containing(schema) do
      assert_matches_json_schema(json_as_array, schema)
    end
  end

  test "when JSON is a string, validates that the schema matches" do
    schema = create(:schema, :location)

    json = build(:response, :location)
    json_as_string = json.to_json

    assert_matches_json_schema(json_as_string, schema)
  end

  test "when JSON is a string, fails with message when negated" do
    schema = create(:schema, :location)

    json = build(:response, :invalid_location)
    json_as_string = json.to_json

    assert_raises_error_containing(schema) do
      assert_matches_json_schema(json_as_string, schema)
    end
  end

  test "the failure message contains the body" do
    schema = create(:schema, :location)

    json = build(:response, :invalid_location)

    assert_raises_error_containing(json) do
      assert_matches_json_schema(json, schema)
    end
  end

  test "the failure message contains the schema" do
    schema = create(:schema, :location)

    json = build(:response, :invalid_location)

    assert_raises_error_containing(schema) do
      assert_matches_json_schema(json, schema)
    end
  end

  test "the failure message when negated, contains the body" do
    schema = create(:schema, :location)

    json = build(:response, :location)

    assert_raises_error_containing(json) do
      refute_matches_json_schema(json, schema)
    end
  end

  test "the failure message when negated, contains the schema" do
    schema = create(:schema, :location)

    json = build(:response, :location)

    assert_raises_error_containing(schema) do
      refute_matches_json_schema(json, schema)
    end
  end

  test "asserts valid JSON against a schema that uses $ref" do
    schema = create(:schema, :referencing_locations)

    json = build(:response, :location)
    json_as_array = [json.to_h]

    assert_matches_json_schema(json_as_array, schema)
  end

  test "refutes valid JSON against a schema that uses $ref" do
    schema = create(:schema, :referencing_locations)

    json = build(:response, :invalid_location)
    json_as_array = [json.to_h]

    refute_matches_json_schema(json_as_array, schema)
  end

  test "validates against a schema that uses nested $refs" do
    items = create(:schema, :referencing_locations)
    schema = create(:schema, :referencing_locations, items: items)

    json = build(:response, :location)
    json_as_array = [[json.to_h]]

    assert_matches_json_schema(json_as_array, schema)
  end

  test "fails against a schema that uses nested $refs" do
    items = create(:schema, :referencing_locations)
    schema = create(:schema, :referencing_locations, items: items)

    json = build(:response, :invalid_location)
    json_as_array = [[json.to_h]]

    refute_matches_json_schema(json_as_array, schema)
  end


  test "validates against a schema referencing with 'definitions'" do
    schema = create(:schema, :referencing_definitions)

    json = build(:response, :location)
    json_as_hash = { "locations" => [json] }

    assert_matches_json_schema(json_as_hash, schema)
  end

  test "fails against a schema referencing with 'definitions'" do
    schema = create(:schema, :referencing_definitions)

    json = build(:response, :invalid_location)
    json_as_hash = { "locations" => [json] }

    refute_matches_json_schema(json_as_hash, schema)
  end

  def assert_raises_error_containing(schema_or_body)
    raised_error = assert_raises(Minitest::Assertion) do
      yield
    end

    sanitized_message = raised_error.message.squish
    json = JSON.pretty_generate(schema_or_body.to_h)
    error_message = json.squish

    assert_includes sanitized_message, error_message
  end

  def with_schema_glob(schema_glob)
    JsonMatchers.schema_glob = schema_glob

    yield
  ensure
    JsonMatchers.schema_glob = nil
  end
end
