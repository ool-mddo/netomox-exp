# frozen_string_literal: true

require 'fileutils'
require 'lib/api/helpers_yang_xml'
require 'lib/api/rest_api_base'
require 'lib/convert_namespace/upper_layer3_filter'
require 'lib/topology_builder/topology_builder'
require_relative 'topology/layer'
require_relative 'topology/layer_type'
require_relative 'topology/verify_layers'
require_relative 'topology/verify_schema'

module NetomoxExp
  module ApiRoute
    # namespace /topology
    class Topology < RestApiBase
      helpers HelpersYangXml

      desc 'Post (register) topology data'
      # rubocop:disable-next Metrics/BlockLength
      resource 'topology' do
        params do
          optional :topology_data, type: Hash, desc: 'RFC8345 topology data'
        end
        post do
          network, snapshot = %i[network snapshot].map { |key| params[key] }
          api_path = "/topologies/#{network}/#{snapshot}/topology"

          topology_data =
            if params.key?(:topology_data)
              logger.debug("[post #{api_path}] posted topology data")
              params[:topology_data]
            else
              query_snapshot_dir = File.join(QUERIES_DIR, network, snapshot)
              logger.debug("[post #{api_path}] query_snapshot_dir: #{query_snapshot_dir}")
              TopologyBuilder.generate_data(query_snapshot_dir)
            end

          # check the data with YANG schema (see NETOMOX_EXP_SCHEMA_CHECK)
          rejected = SchemaChecker.new(logger:).rejection(topology_data, "#{network}/#{snapshot}")
          error!(rejected.last, rejected.first) if rejected

          # generate(overwrite) topology data
          topology_dir = File.join(TOPOLOGIES_DIR, network, snapshot)
          topology_file = File.join(topology_dir, 'topology.json')
          save_json_file(topology_file, topology_data)

          # response (echo-back saved data)
          read_topology_file(network, snapshot)
        end

        desc 'Get topology data (XML with `Accept: application/yang-data+xml`)'
        get do
          network, snapshot = %i[network snapshot].map { |key| params[key] }
          topology_data = read_topology_file(network, snapshot)
          header 'Vary', 'Accept'

          # response
          yang_xml_requested? ? respond_yang_xml(topology_data) : topology_data
        end

        desc 'Get topology data (L3+ layers)'
        get 'upper_layer3' do
          network, snapshot = %i[network snapshot].map { |key| params[key] }
          layer_filter = ConvertNamespace::UpperLayer3Filter.new(read_topology_file(network, snapshot))

          # response
          layer_filter.filter
        end

        # NOTICE: url match sequence
        mount ApiRoute::LayerType # 1st match; /layer_type_:layer_type
        mount ApiRoute::VerifyLayers # 2nd match; /verify (must be before /:layer, or it is shadowed)
        mount ApiRoute::VerifySchema # /verify_schema (must be before /:layer, too)
        mount ApiRoute::Layer # 3rd match; /:layer
      end
    end
  end
end
