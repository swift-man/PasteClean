# frozen_string_literal: true

require 'base64'
require 'json'
require 'net/http'
require 'openssl'
require 'time'

class Apple
  def initialize
    pem = ENV['ASC_PRIVATE_KEY'] || Base64.decode64(ENV.fetch('ASC_KEY_P8_BASE64'))
    @key = OpenSSL::PKey::EC.new(pem)
  end

  def encode(value)
    Base64.urlsafe_encode64(value, padding: false)
  end

  def token
    now = Time.now.to_i
    header = { alg: 'ES256', kid: ENV.fetch('ASC_KEY_ID'), typ: 'JWT' }
    claims = { iss: ENV.fetch('ASC_ISSUER_ID'), aud: 'appstoreconnect-v1', iat: now, exp: now + 600 }
    input = [header, claims].map { |v| encode(JSON.generate(v)) }.join('.')
    signature = @key.sign(OpenSSL::Digest::SHA256.new, input)
    raw = OpenSSL::ASN1.decode(signature).value.map { |v| v.value.to_s(2).rjust(32, "\0") }.join
    "#{input}.#{encode(raw)}"
  end

  def request(path, body = nil)
    uri = URI.join('https://api.appstoreconnect.apple.com/v1/', path)
    raise 'Unexpected Apple URL' unless uri.is_a?(URI::HTTPS) && uri.host == 'api.appstoreconnect.apple.com' && uri.port == 443

    req = body ? Net::HTTP::Post.new(uri) : Net::HTTP::Get.new(uri)
    req['Authorization'] = "Bearer #{token}"
    if body
      req['Content-Type'] = 'application/json'
      req.body = JSON.generate(data: body)
    end
    response = Net::HTTP.start(uri.host, 443, use_ssl: true, open_timeout: 15, read_timeout: 45) { |http| http.request(req) }
    raise "Apple #{req.method} #{uri.path} HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

    response.body.to_s.empty? ? {} : JSON.parse(response.body)
  end

  def list(path, filters)
    params = filters.map { |key, value| ["filter[#{key}]", value] }
    url = "#{path}?#{URI.encode_www_form(params)}"
    rows = []
    while url
      page = request(url)
      rows.concat(page.fetch('data'))
      url = page.dig('links', 'next')
    end
    rows
  end
end

class Flight
  def initialize(api, bundle, platform)
    @api = api
    apps = api.list('apps', bundleId: bundle)
    raise 'Check App Store Connect registration' unless apps.size == 1 && apps.first.dig('attributes', 'bundleId') == bundle

    @app = apps.first.fetch('id')
    @filters = { app: @app, 'preReleaseVersion.platform' => platform }
  end

  def plan(now = Time.now.utc)
    builds = @api.list('builds', @filters)
    attrs = builds.map { |b| b.fetch('attributes') }
    raise 'Wait for Apple processing' if attrs.any? { |a| a.fetch('processingState') == 'PROCESSING' }

    highest = attrs.map do |a|
      value = a.fetch('version')
      raise 'Invalid Apple build number' unless value.match?(/\A\d+(?:\.\d+){0,2}\z/)

      value.to_i
    end.max || 0
    raise 'Check build number range' if highest >= 9999

    live = attrs.select { |a| a.fetch('processingState') == 'VALID' && a.fetch('expired') == false }
    expiry = live.map { |a| Time.iso8601(a.fetch('expirationDate')) }.max
    due = !expiry || expiry <= now + 7 * 86_400
    puts "TestFlight expiry #{expiry || 'none'}, renewal #{due}"
    { due: due, number: highest + 1 }
  end

  def groups(extra = {})
    @api.list('betaGroups', { app: @app, isInternalGroup: true }.merge(extra)).select do |g|
      g.dig('attributes', 'isInternalGroup') == true && g.dig('attributes', 'name') == '고라니'
    end
  end

  def internal_group
    matches = groups
    if matches.empty?
      @api.request('betaGroups', type: 'betaGroups', attributes: {
                     name: '고라니', isInternalGroup: true, hasAccessToAllBuilds: false
                   }, relationships: { app: { data: { type: 'apps', id: @app } } })
      matches = groups
    end
    raise 'Check internal group' unless matches.size == 1

    matches.first.fetch('id')
  end

  def assign(number, version)
    raise 'Missing build identity' if number.to_s.empty? || version.to_s.empty?

    posted = false
    group = nil
    60.times do |i|
      sleep 20 unless i.zero?
      matches = @api.list('builds', @filters.merge(version: number, 'preReleaseVersion.version' => version))
      next if matches.empty?
      raise 'Ambiguous TestFlight build' unless matches.size == 1

      build = matches.first
      attrs = build.fetch('attributes')
      next if attrs.fetch('processingState') == 'PROCESSING'
      raise 'Invalid or expired build' unless attrs['processingState'] == 'VALID' && attrs['expired'] == false

      id = build.fetch('id')
      state = @api.request("builds/#{id}/buildBetaDetail").fetch('data').fetch('attributes').fetch('internalBuildState')
      next if state == 'PROCESSING'
      raise "Internal testing unavailable: #{state}" unless %w[READY_FOR_BETA_TESTING IN_BETA_TESTING].include?(state)

      group ||= internal_group
      linked = groups(builds: id).any? { |item| item.fetch('id') == group }
      return puts("Internal group verified for #{version} (#{number})") if linked
      next if posted

      @api.request("betaGroups/#{group}/relationships/builds", [{ type: 'builds', id: id }])
      posted = true
    end
    raise 'Check Apple processing and group assignment before retrying'
  end
end

if $PROGRAM_NAME == __FILE__
  command, platform, number, version = ARGV
  abort 'main only' unless ENV['GITHUB_REF'] == 'refs/heads/main'
  target = { "macOS" => "MAC_OS" }.fetch(platform)
  flight = Flight.new(Apple.new, 'me.gorani.PasteClean', target)
  case command
  when 'plan'
    File.open(ENV.fetch('GITHUB_OUTPUT'), 'a') do |file|
      flight.plan.each { |key, value| file.puts "#{key}=#{value}" }
    end
  when 'assign'
    flight.assign(number, version)
  else
    abort 'Expected plan or assign'
  end
end
