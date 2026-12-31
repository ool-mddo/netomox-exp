# frozen_string_literal: true

require 'spec_helper'
require 'lib/netomox_exp'
require 'lib/schema_check/schema_checker'

RSpec.describe NetomoxExp::SchemaChecker do
  it 'checks the data as it is written into a file (e.g. symbol keys)' do
    data = { 'ietf-network:networks': { network: [{ 'network-id': 'layer3' }] } }
    expect(described_class.new.check(data).messages).to eq([])
  end
end
