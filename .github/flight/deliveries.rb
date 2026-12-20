# frozen_string_literal: true

require 'open3'
require 'json'

# An immutable claim survives a lost response, a new commit and a different next number.
class Deliveries
  def initialize(platform, sha, refs)
    @platform = platform
    @sha = sha
    @claims = {}
    @linked = {}
    @closed = {}
    refs.each do |item|
      ref = item.fetch('ref')
      next unless ref.start_with?("refs/tags/tf-closed/#{platform}/") || ref.start_with?("refs/tags/tf-claim/#{platform}/", "refs/tags/tf-linked/#{platform}/")

      _, _, stage, _, version, number, extra = ref.split('/')
      validate(version, number)
      target = item.fetch('object')
      raise 'Invalid delivery tag' unless !extra && target['type'] == 'commit' && /\A[a-f0-9]{40}\z/.match?(target['sha'])

      { 'tf-claim' => @claims, 'tf-closed' => @closed, 'tf-linked' => @linked }.fetch(stage)[[version, number]] = target['sha']
    end
    raise 'Conflicting outcomes' unless (@closed.keys & @linked.keys).empty?
    raise 'Orphaned closure' unless @closed.all? { |key, commit| @claims[key] == commit }
    raise 'Inconsistent delivery tags' unless @linked.all? { |key, commit| @claims[key] == commit }
    raise 'Check overlapping TestFlight claims' if pending.size > 1
  end

  def self.load(platform)
    path = "repos/#{ENV.fetch('GITHUB_REPOSITORY')}/git/matching-refs/tags/tf-"
    output, status = Open3.capture2('gh', 'api', '--paginate', path, '--jq', '.[] | @json')
    raise 'Cannot read delivery tags' unless status.success?

    new(platform, ENV.fetch('GITHUB_SHA'), output.lines.map { |line| JSON.parse(line) })
  end

  def already_delivered?
    @linked.value?(@sha)
  end

  def pending
    @claims.keys - @linked.keys - @closed.keys
  end

  def resume(flight)
    return false if pending.empty?

    version, number = pending.first
    puts "Resuming internal assignment for #{version} (#{number}); verify Apple before releasing any unresolved claim"
    finish(flight, number, version, attempts: 3)
    @claims[[version, number]] == @sha
  rescue Flight::TerminalBuild => e
    key = [version, number]
    mark('closed', key, @claims.fetch(key))
    @closed[key] = @claims.fetch(key)
    warn "::warning::Closed #{version} (#{number}): #{e.message}"
    false
  end

  def finish(flight, number, version, attempts: 60)
    validate(version, number)
    key = [version, number]
    raise 'Resolve previous upload first' unless pending.empty? || pending == [key]

    unless @claims.key?(key)
      mark('claim', key, @sha)
      @claims[key] = @sha
    end
    raise 'Delivery already closed' if @closed.key?(key)

    flight.assign(number, version, attempts: attempts)
    return if @linked.key?(key)

    mark('linked', key, @claims[key])
    @linked[key] = @claims[key]
  end

  private

  def validate(version, number)
    pattern = /\A\d+(?:\.\d+){0,2}\z/
    raise 'Invalid delivery identity' unless pattern.match?(version) && pattern.match?(number)
  end

  def mark(stage, key, sha)
    ref = "refs/tags/tf-#{stage}/#{@platform}/#{key.join('/')}"
    path = "repos/#{ENV.fetch('GITHUB_REPOSITORY')}/git/refs"
    return if system('gh', 'api', '--method', 'POST', path, '-f', "ref=#{ref}", '-f', "sha=#{sha}", '--silent')

    raise "Check delivery marker #{ref}"
  end
end
