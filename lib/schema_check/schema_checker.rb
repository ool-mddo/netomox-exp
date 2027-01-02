# frozen_string_literal: true

require 'json'

module NetomoxExp
  # YANG schema check of topology data, with topolint gem
  class SchemaChecker
    # raised when the check could not be done (no yanglint, no gem, etc)
    class Unavailable < StandardError; end
    # raised when a specified network is not found in the data
    class NetworkNotFound < StandardError; end

    MODES = %w[off warn strict].freeze
    DEFAULT_MODE = 'warn'
    ENV_KEY = 'NETOMOX_EXP_SCHEMA_CHECK'
    # number of messages to write into the log
    LOG_MESSAGES = 10

    # @param [Logger] logger
    def initialize(logger: NetomoxExp.logger)
      @logger = logger
    end

    # @return [String] mode of the check at saving topology data
    def mode
      value = ENV.fetch(ENV_KEY, '')
      # empty: not set in docker compose environment
      return DEFAULT_MODE if value.empty?
      return value if MODES.include?(value)

      @logger.error "[schema-check] unknown #{ENV_KEY}=#{value}, use `#{DEFAULT_MODE}`"
      DEFAULT_MODE
    end

    # @param [Hash] data Topology data
    # @param [Array<String>] networks Network names to check (all networks if empty)
    # @return [Topolint::Result]
    # @raise [NetworkNotFound]
    # @raise [Unavailable]
    def check(data, networks: [])
      with_validator(data) { |validator, input| validator.validate(input, networks:) }
    end

    # Check the data and convert it into XML
    # @param [Hash] data Topology data
    # @return [Topolint::Result] `output` has the XML text if the data is valid
    # @raise [Unavailable]
    def to_xml(data)
      with_validator(data) { |validator, input| validator.to_xml(input) }
    end

    # Check the data before saving it, according to the mode
    # @param [Hash] data Topology data to save
    # @param [String] label Name of the data for logs
    # @return [Array(Integer, Hash), nil] status and response body to refuse the data, nil to save it
    def rejection(data, label)
      current_mode = mode
      return nil if current_mode == 'off'

      result = check(data)
      return nil if result.valid?

      log_violations(result, label)
      current_mode == 'strict' ? [422, result.to_h] : nil
    rescue Unavailable => e
      @logger.error "[schema-check] #{label}: could not check: #{e.message}"
      current_mode == 'strict' ? [503, { error: "schema check is unavailable: #{e.message}" }] : nil
    end

    private

    # run the block with the validator, and unify errors of it
    def with_validator(data)
      validator = load_validator
      # check the data as it will be written into a file
      yield validator, JSON.parse(JSON.generate(data))
    rescue Unavailable
      raise
    rescue StandardError => e
      # NOTE: Topolint is not defined if the gem could not be loaded
      raise NetworkNotFound, e.message if defined?(Topolint::NetworkNotFound) && e.is_a?(Topolint::NetworkNotFound)

      raise Unavailable, "#{e.class}: #{e.message}"
    end

    # NOTE: load topolint at the first check, to run the server without it (e.g. an old container image)
    def load_validator
      require 'topolint'
      Topolint::Validator.new
    rescue LoadError => e
      raise Unavailable, e.message
    end

    def log_violations(result, label)
      messages = result.messages
      @logger.warn "[schema-check] #{label}: #{messages.length} violations"
      messages.first(LOG_MESSAGES).each do |m|
        @logger.warn "[schema-check] #{label}: #{m.severity} #{m.path} #{m.message}"
      end
    end
  end
end
