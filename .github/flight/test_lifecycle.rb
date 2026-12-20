# frozen_string_literal: true

require_relative 'lifecycle'

class FakeApple
  attr_accessor :builds, :groups, :accessible
  attr_reader :posts

  def initialize
    @posts = []
    @groups = []
    @builds = []
  end

  def list(path, filters)
    case path
    when 'apps' then [{ 'id' => '42', 'attributes' => { 'bundleId' => 'app' } }]
    when 'builds'
      raise unless filters[:app] == '42' && filters['preReleaseVersion.platform'] == 'MAC_OS'
      return accessible if filters[:betaGroups] && accessible

      if filters.key?(:version)
        raise unless filters[:version] == '8' && filters['preReleaseVersion.version'] == '1.2'
      end
      builds
    when 'betaGroups'
      return [] if filters[:builds] && !posts.include?('betaGroups/internal/relationships/builds')

      groups
    else raise path
    end
  end

  def request(path, body = nil)
    return { 'data' => { 'attributes' => { 'internalBuildState' => 'READY_FOR_BETA_TESTING' } } } unless body

    @posts << path
    if path == 'betaGroups'
      raise unless body[:attributes][:isInternalGroup] && !body[:attributes][:hasAccessToAllBuilds]

      @groups << { 'id' => 'internal', 'attributes' => { 'name' => '고라니', 'isInternalGroup' => true } }
    else
      raise unless body == [{ type: 'builds', id: 'target' }]
    end
  end
end

api = FakeApple.new
flight = Flight.new(api, 'app', 'MAC_OS')
def flight.sleep(_seconds); end
now = Time.utc(2026, 1, 1)
raise unless flight.plan(now) == { due: true, number: 1 }

attrs = { 'version' => '8', 'expired' => false, 'processingState' => 'VALID' }
api.builds = [{ 'id' => 'target', 'attributes' => attrs }]
api.groups << { 'id' => 'internal', 'attributes' => { 'name' => '고라니', 'isInternalGroup' => true } }
api.groups.first['attributes']['hasAccessToAllBuilds'] = true
flight.assign('8', '1.2')
raise unless api.posts.empty?
api.groups.first['attributes']['hasAccessToAllBuilds'] = false
attrs['expirationDate'] = (now + 604_800).iso8601
raise unless flight.plan(now) == { due: true, number: 9 }

attrs['expirationDate'] = (now + 604_801).iso8601
raise if flight.plan(now)[:due]

api.accessible = []
raise unless flight.plan(now)[:due]
api.accessible = nil
api.groups.clear
raise unless flight.plan(now)[:due]

attrs['expired'] = true
raise unless flight.plan(now)[:due]

attrs['expired'] = false
attrs['processingState'] = 'PROCESSING'
begin
  flight.plan(now)
  raise 'Processing allowed'
rescue RuntimeError => e
  raise unless e.message.include?('Wait for Apple')
end
attrs['processingState'] = 'VALID'
api.groups << { 'id' => 'external', 'attributes' => { 'name' => '고라니', 'isInternalGroup' => false } }
2.times { flight.assign('8', '1.2') }
raise unless api.posts == ['betaGroups', 'betaGroups/internal/relationships/builds']

class TestTransport < Apple
  attr_reader :waits

  def initialize
    @waits = []
  end

  def send_request(_path, _body)
    raise Temporary, 5 if waits.empty?
    raise Net::ReadTimeout if waits.size == 1

    :ok
  end

  def sleep(seconds)
    waits << seconds
  end
end

transport = TestTransport.new
raise unless transport.request('builds') == :ok && transport.waits == [5, 2]

begin
  TestTransport.new.request('betaGroups', {})
  raise 'POST retried'
rescue Apple::Temporary
  # A write with an uncertain result must be read back on a later attempt.
end

class FakeDeliveries < Deliveries
  attr_reader :writes

  def mark(*args)
    (@writes ||= []) << args
  end
end

sha = 'a' * 40
claim = { 'ref' => 'refs/tags/tf-claim/macOS/1.2/8', 'object' => { 'type' => 'commit', 'sha' => sha } }
ledger = FakeDeliveries.new('macOS', sha, [claim])
api.builds = []
begin
  ledger.resume(flight)
  raise 'Missing upload was ignored'
rescue RuntimeError => e
  raise unless e.message.include?('Check Apple')
end
raise unless ledger.pending == [['1.2', '8']] && !ledger.writes

api.builds = [{ 'id' => 'target', 'attributes' => attrs }]
api.posts.clear
raise unless ledger.resume(flight)
raise unless ledger.writes == [['linked', ['1.2', '8'], sha]]
raise if ledger.resume(flight)
raise unless api.posts == ['betaGroups/internal/relationships/builds']

other = FakeDeliveries.new('macOS', 'b' * 40, [claim])
begin
  other.finish(flight, '9', '1.2')
  raise 'Changed build bypassed reservation'
rescue RuntimeError => e
  raise unless e.message.include?('Resolve previous')
end
raise if other.resume(flight)
raise unless other.writes == [['linked', ['1.2', '8'], sha]]

require_relative 'legacy'
def old_tag(kind, sha, suffix = '')
  { 'ref' => "refs/tags/testflight-#{kind}/macOS/#{sha}#{suffix}", 'object' => { 'type' => 'commit', 'sha' => sha } }
end
pair = [old_tag('upload', sha), old_tag('exported', sha)]
raise unless previously_exported?(pair, 'macOS', sha)

begin
  previously_exported?(pair + [old_tag('upload', sha, '-renew-8')], 'macOS', sha)
  raise 'Orphaned renewal not detected'
rescue RuntimeError => e
  raise unless e.message.include?('Unresolved legacy')
end

raise unless transport.retry_delay('malformed').nil? && transport.retry_delay('4') == 4

%w[INVALID FAILED EXPIRED].each do |state|
  attrs['processingState'] = state == 'EXPIRED' ? 'VALID' : state
  attrs['expired'] = state == 'EXPIRED'
  failed = FakeDeliveries.new('macOS', 'b' * 40, [claim])
  raise if failed.resume(flight)
  raise unless failed.writes == [['closed', ['1.2', '8'], sha]]
  closed = claim.merge('ref' => claim['ref'].sub('tf-claim', 'tf-closed'))
  restored = FakeDeliveries.new('macOS', sha, [claim, closed])
  raise unless restored.pending.empty? && !restored.resume(flight)
end
attrs['processingState'] = 'PROCESSING'
attrs['expired'] = false
pending = FakeDeliveries.new('macOS', sha, [claim])
begin
  pending.resume(flight)
  raise 'Processing should block the next upload'
rescue RuntimeError => e
  raise unless e.message.include?('Check Apple') && !pending.writes
end
