# frozen_string_literal: true

require 'lib/api/rest_api_base'
require 'lib/schema_check/schema_checker'

module NetomoxExp
  module ApiRoute
    # resource /verify_schema
    class VerifySchema < RestApiBase
      resource 'verify_schema' do
        desc 'Check saved topology data with YANG schema'
        params do
          optional :layer, type: String, desc: 'Network layer (all layers if omitted)'
        end
        get do
          network, snapshot, layer = %i[network snapshot layer].map { |key| params[key] }
          topology_data = read_topology_file(network, snapshot)
          begin
            SchemaChecker.new(logger:).check(topology_data, networks: [layer].compact).to_h
          rescue SchemaChecker::NetworkNotFound => e
            error!(e.message, 404)
          rescue SchemaChecker::Unavailable => e
            error!("schema check is unavailable: #{e.message}", 503)
          end
        end
      end
    end
  end
end
