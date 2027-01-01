# frozen_string_literal: true

require 'lib/netomox_exp'
require 'lib/usecase_deliverer/external_as_topology/bgp_proc_data_builder'

RSpec.describe NetomoxExp::UsecaseDeliverer::BgpProcDataBuilder do
  it 'names statements of the default policies with String' do
    statements = described_class::DEFAULT_POLICIES.flat_map { |policy| policy.fetch(:statements, []) }
    expect(statements).not_to be_empty
    expect(statements.map { |s| s[:name] }).to all(be_a(String))
  end
end
