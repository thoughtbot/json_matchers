module JsonMatchers
  InvalidSchemaError = Class.new(StandardError)
  MissingSchema = Class.new(Errno::ENOENT)

  # Raised by an adapter when a schema refers to a schema that can't be found.
  # The assertion fails with its message.
  UnresolvableReferenceError = Class.new(StandardError)
end
