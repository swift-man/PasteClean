# frozen_string_literal: true

require_relative 'lifecycle'

class FakeApple
  attr_accessor :builds, :groups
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
      raise unless filters[:app] == '42' && filters['preReleaseVersion.platform'] == 'IOS'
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
flight = Flight.new(api, 'app', 'IOS')
def flight.sleep(_seconds); end
now = Time.utc(2026, 1, 1)
raise unless flight.plan(now) == { due: true, number: 1 }

attrs = { 'version' => '8', 'expired' => false, 'processingState' => 'VALID' }
api.builds = [{ 'id' => 'target', 'attributes' => attrs }]
attrs['expirationDate'] = (now + 604_800).iso8601
raise unless flight.plan(now) == { due: true, number: 9 }

attrs['expirationDate'] = (now + 604_801).iso8601
raise if flight.plan(now)[:due]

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
