## [0.10.2]
- `RegistrationsController#create`: a device that registers several passes at once gets a single row. The requests raced each other in `find_or_create_by!`: some inserted a second row, others failed the uniqueness validation and answered 500, leaving that pass unregistered. `Passkit::Device.register!` creates the row under a PostgreSQL advisory lock per device; other databases keep the previous behavior. No migration needed.

## [0.10.1]
- Allows rubyzip 3 (`>= 2.0`, `< 4`), which fixes GHSA-47m2-wp7j-p9vc (path traversal on extraction, fixed in 3.4.0). rubyzip 3 writes Zip64 extra fields by default; to keep the `.pkpass` files as they were with rubyzip 2, set `Zip.write_zip64_support = false` in an initializer.

## [0.10.0]
- The engine tells the app when passes gain or lose a device, through `ActiveSupport::Notifications`: `registered.passkit` when a device registers a pass (only the first time), and `unregistered.passkit` when Wallet unregisters it (`reason: "device"`) or APNs reports the device's token as gone (`reason: "token_gone"`). The payload is `{pass_ids:, reason:}`, without device identifiers. `Passkit.notify` sends them; a subscriber should rescue its own errors, since an exception there reaches the request.

## [0.9.1]
- `RegistrationsController#destroy` (Wallet unregistering a pass) finds the device by its library identifier. It compared the identifier with `passkit_device_id`, which cast it to an integer (`"3a8f…"` → 3, `"a8f…"` → NULL), so a removed pass kept its registration and its device stayed on the pass's push list. Registrations left behind before this version stay until APNs reports their token as gone.
- `show` and `destroy` treat every row with the device's identifier as that device. A device that registers several passes at once can land in more than one row (`find_or_create_by!` races itself), each holding some of its passes; `show` used to list only the passes of one row, so the others never updated on that device.
- Removed the unused private `register_device`.

## [0.9.0]
- APNs: a push that gets no answer no longer waits 60 s and is lost. It waits `apns_push_timeout` (default 10 s), closes the connection (a connection left idle can be cut on the way without either end noticing, and stayed in the pool for minutes) and goes once more over a new one. A socket error does the same.
- APNs: a pooled connection unused for `apns_idle_reconnect_after` seconds (default 240, nil to keep it) is reopened before the next push.
- `notify_pass_update(pass, devices: nil)` returns the devices worth pushing again later (no answer after reconnecting, 429, 5xx) instead of reporting them, so the app can retry with backoff; `devices:` pushes only to those. Pushes APNs rejects for good still reach `push_error_handler` and gone tokens still remove the device.
- Destroying a `Passkit::Pass` deletes its registrations.

## [0.8.0]
- **Breaking:** signing material comes from `config.signing_material_resolver`, a callable that receives a pass type identifier and returns a `Passkit::SigningMaterial` (certificate, key and WWDR intermediate; `from_p12` or `from_pem`). `certificate_key`, `private_p12_certificate`, `apple_intermediate_certificate` and their `PASSKIT_*` variables are gone, and `Generator` no longer reads certificate files at load time.
- Several pass type identifiers per app: `passkit_passes.pass_type_identifier` stores the identifier a pass was issued with (filled by `Factory.create_pass`, never overwritten) and wins over the pass class. Apps upgrading add the column themselves; without it everything keeps using the pass class. `RegistrationsController#show` lists only the passes of the requested identifier.
- APNs: one connection pool per pass type identifier, authenticated with that identifier's certificate. A renewed certificate replaces its pool on the next push. A token APNs reports as gone (410, `BadDeviceToken`, `Unregistered`) removes the device and its registrations; other rejected pushes and timeouts reach `push_error_handler` as `Passkit::PushError`.
- Removed `Factory.update_pass` and `PassUpdater`: passes are built on demand by `PassesController`, and updates only need a push.
- `Factory.create_pass` accepts the pass class or its name.

## [0.7.2]
- APNs: `PushNotificationService` keeps a per-process pool of persistent connections (`Apnotic::ConnectionPool`) instead of opening one per notification. New settings: `apns_pool_size` (default 5) and `push_error_handler` (called with socket errors). `reset_connection_pool!` closes them, e.g. after rotating the certificate.
- `PassesController#show` and `#create` delete the generated `.pkpass` and its build folder after responding; they used to stay in `tmp/passkit` forever. New `Passkit::Generator.cleanup(path)`.
- `RegistrationsController#show` returns `lastUpdated` with microseconds. Truncated to seconds, the latest pass was newer than its own tag and was listed again on every "what changed?" check: the device re-downloaded an unchanged pass and logged "lastUpdated tag remained the same". Second-precision tags already on devices keep working.

## [0.7.1]
- `additional_pass_data`: pass.json keys the gem doesn't model (an extra style dictionary such as `posterGeneric`, `relevantDates`, `featuredActions`), deep merged last. Empty by default, so existing passes are unchanged.

## [0.7.0]
- [#25](https://github.com/coorasse/passkit/pull/25): Change the label default color to black.

## [0.6.1]

- [#21](https://github.com/coorasse/passkit/pull/21): Support an ecryption key via `PASSKIT_URL_ENCRYPTION_KEY` environment variable.

## [0.6.0]

- [#20](https://github.com/coorasse/passkit/pull/20): Many new attributes added.

## [0.5.4]

- Fix last-modified header format. Return it in RFC 2616 format.

## [0.5.3]

- [#15](https://github.com/coorasse/passkit/pull/15): Send correct headers also on passes_controller


## [0.5.2]

- [#14](https://github.com/coorasse/passkit/pull/14): Send correct headers with previews so it auto-adds on iOS

## [0.5.1]

- [#13](https://github.com/coorasse/passkit/pull/13): Added sharingProhibited 
- [#13](https://github.com/coorasse/passkit/pull/13): Added maxDistance
- [#13](https://github.com/coorasse/passkit/pull/13): Allow custom files with add_other_files

## [0.5.0]

- Allow configuring labelColor
- Allow receiving the same push otken with different device identifiers
- Make the last_update more flexible

## [0.4.2]

- Fix the unregister endpoint.

## [0.4.1]

- Allow the registration of two passes on the same device.

## [0.4.0]

- Allow to use the dashboard also in production.
- Allow to protect the dashboard using different strategies. Basic auth is default.
- Breaking: now your Passkit dashboard is mounted under `/passkit/dashboard` instead of just `/passkit`. 

## [0.3.3]

- Fix previews page.

## [0.3.2]

## [0.3.1]

## [0.3.0]

## [0.2.0]

## [0.1.0]

- Initial release.
