# frozen_string_literal: true

source 'https://rubygems.org'

git_source(:github) { |repo_name| "https://github.com/#{repo_name}" }

group :production do
  source 'https://rubygems.pkg.github.com/ool-mddo' do
    gem 'netomox', '>= 0.15.1'
  end

  gem 'csv'
  gem 'grape', '>= 1.7.0'
  gem 'hashie', '>= 4.1.0'
  gem 'httpclient', '>= 2.8.3'
  gem 'ipaddress', '~> 0.8.3'
  gem 'json', '~> 3.0'
  gem 'rack', '>= 1.3.0', '< 3' # grape restriction
  gem 'rake', '>= 13.0.6'
  gem 'thor', '~> 1.2.1'
  # YANG schema check of topology data (yanglint is required at runtime)
  # NOTE: a locally built gem until topolint is published (see docs/api/verification.md)
  gem 'topolint', path: 'local_gems/topolint-0.1.1'
  gem 'webrick', '~> 1.8.2'
end

group :development do
  gem 'rerun', '>= 0.14.0'
  gem 'rubocop', '>= 1.65'
  gem 'rubocop-rake', require: false
  gem 'yard', '>= 0.9.20'
end

# test gems: NOT installed by default (e.g. in the container image).
# enable with `bundle config set --local with test` or `BUNDLE_WITH=test`
group :test, optional: true do
  gem 'rack-test', '>= 2.0'
  gem 'rspec', '>= 3.13'
end
