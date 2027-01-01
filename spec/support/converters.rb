# frozen_string_literal: true

require 'lib/convert_namespace/namespace_converter'

# helpers to build namespace converters from fixtures
module ConverterHelper
  module_function

  # @param [Hash] topology_data original topology
  # @return [NetomoxExp::ConvertNamespace::NamespaceConverter]
  def ns_converter_for(topology_data)
    NetomoxExp::ConvertNamespace::NamespaceConverter.new.tap { |c| c.load_origin_topology(topology_data) }
  end

  # the topology with layer3 node flags at the given position (independent of the position in the source)
  # @param [Hash] topology_data RFC8345 topology data (not changed)
  # @param [Symbol] position :attribute (l3 node attribute) or :top_level (old form)
  def with_flags_at(topology_data, position)
    data = FixtureHelper.deep_dup(topology_data)
    l3 = data['ietf-network:networks']['network'].find { |nw| nw['network-id'] == 'layer3' }
    l3['node'].each { |node| move_flags(node, position) }
    data
  end

  def move_flags(node, position)
    attr = node['mddo-topology:l3-node-attributes']
    flags = (node.delete('flag') || []) | (attr.delete('flag') || [])
    (position == :attribute ? attr : node)['flag'] = flags unless flags.empty?
  end

  # @return [Array<Hash>] links of the network of RFC8345 topology
  def links_of(topology_data, network_id)
    nw = topology_data['ietf-network:networks']['network'].find { |n| n['network-id'] == network_id }
    nw['ietf-network-topology:link']
  end

  # @return [Array<Hash>] nodes of the network of RFC8345 topology
  def nodes_of(topology_data, network_id)
    nw = topology_data['ietf-network:networks']['network'].find { |n| n['network-id'] == network_id }
    nw['node']
  end
end
