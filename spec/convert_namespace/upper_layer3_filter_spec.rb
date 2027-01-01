# frozen_string_literal: true

require 'lib/convert_namespace/upper_layer3_filter'

RSpec.describe NetomoxExp::ConvertNamespace::UpperLayer3Filter do
  let(:original) { FixtureHelper.fw_topology }
  let(:filtered) { described_class.new(original).filter }

  def network_ids(topology)
    topology['ietf-network:networks']['network'].map { |nw| nw['network-id'] }
  end

  it 'keeps layer3 and upper layers only' do
    expect(network_ids(filtered)).to match_array %w[layer3 ospf_area0 ospf_area10 ospf_area20]
  end

  it 'does not rename nodes or term-points' do
    l3 = ConverterHelper.nodes_of(filtered, 'layer3')
    expect(l3.map { |n| n['node-id'] }).to match_array(ConverterHelper.nodes_of(original, 'layer3').map { |n|
      n['node-id']
    })
  end

  it 'keeps the attribute of the networks container' do
    attr_key = 'mddo-topology:networks-attributes'
    flagged = original.merge(
      'ietf-network:networks' => original['ietf-network:networks'].merge(attr_key => { 'flag' => %w[blueprint=bp1] })
    )
    expect(described_class.new(flagged).filter.dig('ietf-network:networks', attr_key, 'flag')).to eq %w[blueprint=bp1]
  end

  it 'keeps the firewall flag of the node attribute' do
    fw_nodes = ConverterHelper.nodes_of(filtered, 'layer3').select do |n|
      n.dig('mddo-topology:l3-node-attributes', 'flag')&.include?('firewall')
    end
    expect(fw_nodes.map { |n| n['node-id'] }).to match_array %w[site-a-fw-1 site-a-fw-2 site-b-fw-1 site-b-fw-2]
  end

  it 'keeps the top-level firewall flag of the old form' do
    old_filtered = described_class.new(ConverterHelper.with_flags_at(original, :top_level)).filter
    fw_nodes = ConverterHelper.nodes_of(old_filtered, 'layer3').select { |n| n['flag']&.include?('firewall') }
    expect(fw_nodes.map { |n| n['node-id'] }).to match_array %w[site-a-fw-1 site-a-fw-2 site-b-fw-1 site-b-fw-2]
  end
end
