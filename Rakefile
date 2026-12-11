# frozen_string_literal: true

begin
  require 'bundler/setup'
rescue LoadError
  puts 'You must `gem install bundler` and `bundle install` to run rake tasks'
end

require 'rdoc/task'

RDoc::Task.new(:rdoc) do |rdoc|
  rdoc.rdoc_dir = 'rdoc'
  rdoc.title    = 'Geomash'
  rdoc.options << '--line-numbers'
  rdoc.rdoc_files.include('README.md')
  rdoc.rdoc_files.include('lib/**/*.rb')
end

Bundler::GemHelper.install_tasks

require 'rake/testtask'

Rake::TestTask.new(:test) do |t|
  t.libs << 'lib'
  t.libs << 'test'
  # test/live talks to real services; run it with the geonames:live task.
  t.test_files = FileList['test/**/*_test.rb'].exclude('test/live/**/*')
  t.verbose = false
end

namespace :geonames do
  desc 'Run the opt-in live Geonames checks (real requests; needs GEOMASH_LIVE_GEONAMES_USERNAME)'
  task :live do
    ruby '-Ilib -Itest test/live/geonames_live_test.rb'
  end
end

namespace :getty do
  desc 'Re-record Getty VCR cassettes (real requests, throttled). Override files with TEST="a.rb b.rb"'
  task :record do
    explicit = ENV.key?('TEST')
    files = (explicit ? ENV.fetch('TEST', nil) : 'test/tgn_test.rb test/tgn_lookup_test.rb test/geomash_test.rb').split
    existing, missing = files.partition { |f| File.exist?(f) }
    if explicit && missing.any?
      abort "getty:record: #{missing.join(', ')} does not exist; check the TEST value (nothing was recorded)"
    end

    missing.each { |f| puts "getty:record: skipping #{f} (does not exist yet)" }

    if existing.empty?
      puts 'getty:record: nothing to record'
    else
      env = { 'GEOMASH_VCR_RECORD' => 'new_episodes' }
      loader = 'ARGV.each { |f| require File.expand_path(f) }'
      ok = system(env, RbConfig.ruby, '-Ilib', '-Itest', '-e', loader, *existing)
      abort 'getty:record: test run failed' unless ok
    end
  end
end

task default: :test
