# frozen_string_literal: true

require 'json'

def previously_exported?(refs, platform, sha)
  tags = { 'upload' => [], 'exported' => [] }
  refs.each do |item|
    ref = item.fetch('ref')
    match = %r{\Arefs/tags/testflight-(upload|exported)/([^/]+)/([0-9a-f]{40})(-renew-\d+)?\z}.match(ref)
    next unless match && match[2] == platform

    raise "Invalid tag #{ref}" unless item.dig('object', 'type') == 'commit' && item.dig('object', 'sha') == match[3]

    tags.fetch(match[1]) << match[3] + match[4].to_s
  end
  raise 'Unresolved legacy upload; check Apple before retrying' unless tags['upload'].sort == tags['exported'].sort

  tags['exported'].any? { |tag| tag.start_with?(sha) }
end

if $PROGRAM_NAME == __FILE__
  exported = previously_exported?($stdin.each_line.map { |line| JSON.parse(line) }, ENV.fetch('PLATFORM'), ENV.fetch('GITHUB_SHA'))
  changed = ENV.fetch('CHANGED') == 'true' && !exported && ENV.fetch('RECOVERED') != 'true'
  upload = ENV.fetch('DUE') == 'true' || changed
  File.open(ENV.fetch('GITHUB_OUTPUT'), 'a') { |out| out.puts "upload=#{upload}" }
end
