require 'spaceship'

# Signs in with the API key the Fastfile uses, or with an Apple ID when no key is set.
def asc_login
  if ENV['ASC_KEY_PATH']
    Spaceship::ConnectAPI.token = Spaceship::ConnectAPI::Token.create(
      key_id: ENV.fetch('ASC_KEY_ID'), issuer_id: ENV['ASC_ISSUER_ID'], filepath: ENV['ASC_KEY_PATH']
    )
  else
    Spaceship::ConnectAPI.login(
      ENV.fetch('FASTLANE_APPLE_ID'), nil, use_portal: false, tunes_team_id: ENV['FASTLANE_ITC_TEAM_ID']
    )
  end
end
