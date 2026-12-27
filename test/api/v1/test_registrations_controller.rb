# frozen_string_literal: true

require "rails_helper"

class TestRegistrationsController < ActionDispatch::IntegrationTest
  include Passkit::Engine.routes.url_helpers

  setup do
    @routes = Passkit::Engine.routes
  end

  def test_create
    Passkit::Factory.create_pass(Passkit::UserStoreCard, User.create!(name: "One"))
    Passkit::Factory.create_pass(Passkit::UserStoreCard, User.create!(name: "Two"))
    pass1 = Passkit::Pass.first
    pass2 = Passkit::Pass.last

    assert_equal 2, Passkit::Pass.count

    register_pass(pass1)
    assert_equal 1, pass1.devices.count

    register_pass(pass2)
    assert_equal 1, pass2.devices.count
  end

  def test_a_known_device_keeps_a_single_row
    2.times { register_pass(new_pass, device_id: "3a8f2c1d9e0b74c3") }

    device = Passkit::Device.find_by!(identifier: "3a8f2c1d9e0b74c3")
    assert_equal 1, Passkit::Device.count
    assert_equal 2, device.passes.count
    assert_equal "1234567890", device.push_token
  end

  # Another request creates the device between the first lookup and the lock. Inserted through
  # the raw connection so the query cache does not notice, as with a request on another server.
  def test_register_finds_the_device_created_while_waiting_for_the_lock
    other_request = lambda do |identifier|
      Passkit::Device.connection.raw_connection.execute(
        "INSERT INTO passkit_devices (identifier, push_token, created_at, updated_at) VALUES (?, 't', '2026-12-26', '2026-12-26')", [identifier]
      )
    end

    device = Passkit::Device.stub(:lock_identifier, other_request) do
      Passkit::Device.cache { Passkit::Device.register!("3a8f2c1d9e0b74c3", push_token: "t") }
    end

    assert_equal [device.id], Passkit::Device.ids
  end

  def test_show_returns_a_tag_that_does_not_list_the_same_pass_again
    pass = create_registered_pass(updated_at: Time.zone.parse("2026-10-05 00:11:50.654321"))

    get device_registrations_path(device_id: "device-1", pass_type_id: pass.pass_type_identifier)
    assert_response :ok
    body = JSON.parse(response.body)
    assert_equal [pass.serial_number], body["serialNumbers"]
    assert_equal "2026-10-05T00:11:50.654321", body["lastUpdated"][0, 26]

    get device_registrations_path(device_id: "device-1", pass_type_id: pass.pass_type_identifier),
      params: {passesUpdatedSince: body["lastUpdated"]}
    assert_response :no_content
  end

  # Devices keep the second-precision tags handed out before the fix: the pass still
  # counts as updated once, and the answer carries the new tag.
  def test_show_accepts_a_second_precision_tag
    pass = create_registered_pass(updated_at: Time.zone.parse("2026-10-05 00:11:50.654321"))

    get device_registrations_path(device_id: "device-1", pass_type_id: pass.pass_type_identifier),
      params: {passesUpdatedSince: "2026-10-05T00:11:50Z"}
    assert_response :ok
    assert_equal "2026-10-05T00:11:50.654321", JSON.parse(response.body)["lastUpdated"][0, 26]
  end

  def test_show_lists_only_the_passes_of_the_requested_identifier
    default_pass = create_registered_pass(updated_at: 1.minute.ago)
    own_pass = create_registered_pass(updated_at: 1.minute.ago, pass_type_identifier: "pass.com.example.company")
    legacy_pass = create_registered_pass(updated_at: 1.minute.ago)
    legacy_pass.update_columns(pass_type_identifier: nil)

    get device_registrations_path(device_id: "device-1", pass_type_id: "pass.com.example.company")
    assert_equal [own_pass.serial_number], JSON.parse(response.body)["serialNumbers"]

    get device_registrations_path(device_id: "device-1", pass_type_id: Passkit.configuration.pass_type_identifier)
    assert_equal [default_pass.serial_number, legacy_pass.serial_number].sort, JSON.parse(response.body)["serialNumbers"].sort
  end

  def test_destroy
    Passkit::Factory.create_pass(Passkit::ExampleStoreCard)
    pass = Passkit::Pass.first
    register_pass(pass)
    destroy_registration(pass)
    assert_response :ok
    assert_equal 0, pass.devices.count
    assert_equal 0, Passkit::Registration.count
    assert_equal 1, Passkit::Pass.count
    assert_equal 1, Passkit::Device.count
  end

  # Wallet sends its device library identifier, a hex string. Cast to an integer it
  # used to name another row ("3a8f..." -> 3) or none, and nothing was deleted.
  def test_destroy_finds_the_device_by_its_library_identifier
    Passkit::Factory.create_pass(Passkit::ExampleStoreCard)
    pass = Passkit::Pass.first
    register_pass(pass, device_id: "a8f2c1d9e0b74c3e")
    register_pass(pass, device_id: "3a8f2c1d9e0b74c3")

    destroy_registration(pass, device_id: "a8f2c1d9e0b74c3e")

    assert_response :ok
    assert_equal ["3a8f2c1d9e0b74c3"], pass.devices.reload.map(&:identifier)
  end

  def test_destroy_keeps_the_other_passes_of_the_device
    kept, removed = 2.times.map { new_pass }
    register_pass(kept, device_id: "3a8f2c1d9e0b74c3")
    register_pass(removed, device_id: "3a8f2c1d9e0b74c3")

    destroy_registration(removed, device_id: "3a8f2c1d9e0b74c3")

    assert_equal 0, removed.devices.count
    assert_equal ["3a8f2c1d9e0b74c3"], kept.devices.map(&:identifier)
  end

  # Two rows with the same identifier (a burst of registrations raced
  # find_or_create_by!), each holding one pass: both passes belong to the device.
  def test_show_lists_the_passes_of_every_copy_of_the_device
    first_pass, second_pass = 2.times.map { new_pass }
    first_pass.registrations.create!(device: raced_device("3a8f2c1d9e0b74c3"))
    second_pass.registrations.create!(device: raced_device("3a8f2c1d9e0b74c3"))

    get device_registrations_path(device_id: "3a8f2c1d9e0b74c3", pass_type_id: first_pass.pass_type_identifier)

    assert_response :ok
    assert_equal [first_pass, second_pass].map(&:serial_number).sort, JSON.parse(response.body)["serialNumbers"].sort
  end

  def test_show_for_an_unknown_device_is_not_found
    get device_registrations_path(device_id: "3a8f2c1d9e0b74c3", pass_type_id: Passkit.configuration.pass_type_identifier)

    assert_response :not_found
  end

  def test_destroy_deletes_the_registration_held_by_another_copy
    pass = new_pass
    raced_device("3a8f2c1d9e0b74c3")
    pass.registrations.create!(device: raced_device("3a8f2c1d9e0b74c3"))

    destroy_registration(pass, device_id: "3a8f2c1d9e0b74c3")

    assert_response :ok
    assert_equal 0, pass.registrations.count
  end

  def test_registering_a_pass_tells_the_app_once
    pass = new_pass
    events = capture_events { 2.times { register_pass(pass, device_id: "3a8f2c1d9e0b74c3") } }

    assert_equal [["registered.passkit", {pass_ids: [pass.id], reason: "device"}]], events
  end

  def test_unregistering_a_pass_tells_the_app_when_something_was_deleted
    pass = new_pass
    register_pass(pass, device_id: "3a8f2c1d9e0b74c3")
    events = capture_events do
      destroy_registration(pass, device_id: "3a8f2c1d9e0b74c3")
      destroy_registration(pass, device_id: "3a8f2c1d9e0b74c3")
    end

    assert_equal [["unregistered.passkit", {pass_ids: [pass.id], reason: "device"}]], events
  end

  def test_destroy_for_an_unknown_device_deletes_nothing
    Passkit::Factory.create_pass(Passkit::ExampleStoreCard)
    pass = Passkit::Pass.first
    register_pass(pass, device_id: "3a8f2c1d9e0b74c3")

    destroy_registration(pass, device_id: "3")

    assert_response :ok
    assert_equal 1, Passkit::Registration.count
  end

  private

  def capture_events(&block)
    events = []
    callback = ->(name, _start, _finish, _id, payload) { events << [name, payload] }
    ActiveSupport::Notifications.subscribed(callback, /\.passkit\z/, &block)
    events
  end

  # The uniqueness validation does not stop two requests at once; skipping it here
  # leaves the same rows the race leaves in production.
  def raced_device(identifier)
    Passkit::Device.new(identifier: identifier, push_token: "t").tap { |device| device.save!(validate: false) }
  end

  def new_pass(pass_type_identifier: Passkit.configuration.pass_type_identifier)
    Passkit::Pass.create!(klass: "Passkit::ExampleStoreCard", serial_number: SecureRandom.uuid,
      authentication_token: SecureRandom.hex, pass_type_identifier: pass_type_identifier)
  end

  def create_registered_pass(updated_at:, pass_type_identifier: Passkit.configuration.pass_type_identifier)
    pass = new_pass(pass_type_identifier: pass_type_identifier)
    device = Passkit::Device.find_or_create_by!(identifier: "device-1") { |d| d.push_token = "token" }
    pass.registrations.create!(device: device)
    pass.update_columns(updated_at: updated_at)
    pass
  end

  def register_pass(pass, device_id: "1")
    post device_register_path(device_id: device_id, pass_type_id: pass.pass_type_identifier, serial_number: pass.serial_number),
      params: {pushToken: "1234567890"}.to_json,
      headers: {"Authorization" => "ApplePass #{pass.authentication_token}"}
  end

  def destroy_registration(pass, device_id: "1")
    delete device_unregister_path(device_id: device_id,
      pass_type_id: pass.pass_type_identifier,
      serial_number: pass.serial_number),
      params: {}.to_json,
      headers: {"Authorization" => "ApplePass #{pass.authentication_token}"}
  end
end
