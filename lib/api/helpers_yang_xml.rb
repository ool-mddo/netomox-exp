# frozen_string_literal: true

require 'lib/schema_check/schema_checker'

module NetomoxExp
  # Helpers to respond topology data as XML (RFC 7950 encoding), selected by the Accept header
  module HelpersYangXml
    YANG_XML_TYPE = 'application/yang-data+xml'

    # NOTE: only the exact media type selects XML; `*/*` or `application/xml` (e.g. of browsers) do not
    # @return [Boolean] true if XML is requested
    def yang_xml_requested?
      env.fetch('HTTP_ACCEPT', '').split(',').any? do |range|
        type, *parameters = range.split(';').map { |s| s.strip.downcase }
        type == YANG_XML_TYPE && parameters.none? { |p| p.match?(/\Aq\s*=\s*0(\.0*)?\z/) }
      end
    end

    # Respond the data as XML, or an error (in JSON) if it cannot be converted
    # @param [Hash] topology_data RFC8345 topology data
    # @return [String] XML text
    def respond_yang_xml(topology_data)
      result = SchemaChecker.new(logger:).to_xml(topology_data)
      error!(result.to_h, 422) unless result.valid?

      content_type YANG_XML_TYPE
      env['api.format'] = :binary # not to be formatted as JSON
      result.output
    rescue SchemaChecker::Unavailable => e
      error!({ error: "XML conversion is unavailable: #{e.message}" }, 503)
    end
  end
end
