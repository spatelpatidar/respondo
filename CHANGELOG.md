# Changelog

## [2.3.1]

### Changed (breaking)
- **`data` is always the JSON:API resource.** A document from jsonapi-serializer / fast_jsonapi
  (`Serializer.new(record).serializable_hash`) is now always unwrapped: `data` is
  `{ id, type, attributes, relationships }` (or an Array of them) instead of `data.data`, with
  `type` and `relationships` kept. Ids and types are strings. The document's `links`, `included` and
  `meta` move into the response `meta`; the envelope (`success`, `message`, `meta`) is unchanged.
  Hashes, arrays and other serializers' output that are not JSON:API documents pass through as before,
  and a plain hash that merely has `id` / `type` keys is never touched.
  Upgrade note: clients reading `data.data.attributes` must read `data.attributes`.
- **Raw ActiveRecord models and relations** passed without a serializer are rendered as the same
  resource shape (`Respondo::JsonapiResource`): string `id`, `type` from the model name, `attributes`
  from `as_json`, `belongs_to` relationships from the foreign key, and `has_many` / `has_one`
  relationships only when already loaded (no N+1). `strict_serialization` still applies.

### Removed (breaking)
- `config.serializer_type`, `config.jsonapi_include_type` and the flattening of JSON:API documents
  (`data = { id, **attributes }`) introduced in 2.3.0. There is a single behaviour, so nothing to set.
  Delete `config.serializer_type = ...` from `config/initializers/respondo.rb`; it now raises
  `NoMethodError`.
- The `--serializer-type` option and the serializer question of `rails generate respondo:install`
  (the generator no longer writes `config.serializer_type`).

## [2.3.0] — Bring your own serializer

### Added
- **`config.serializer_type`** (`:none` default, `:fast_jsonapi`, `:jsonapi`, `:jsonapi_serializer`,
  `:blueprinter`, `:ams`, `:active_model_serializers`, `:json`). With a JSON:API type,
  `render_ok(data: Serializer.new(record).serializable_hash)` returns flat `data`
  (`{ id, **attributes }` or an Array) instead of `data.data.attributes`; the document's `links`,
  `included` and `meta` move into the response `meta`. Controllers keep passing `.serializable_hash`
  unchanged. Opt-in: the default keeps the plain pass-through behaviour. Names are normalised
  (case, `-` to `_`); an unknown type raises `ArgumentError`.
- `config.jsonapi_include_type` (default `false`) keeps `type` on flattened resources.
- `Respondo::SerializerAdapters` (called from `ResponseBuilder#build`). Lifted meta is merged after
  `default_meta` and before caller `meta:`; `request_id` and `timestamp` stay authoritative.
- `rails generate respondo:install` now asks which serializer you use (pre-selected from `Gemfile.lock`)
  and writes `config.serializer_type` into the initializer. Non-interactive:
  `--serializer-type=fast_jsonapi`.

Limits: `relationships` are not copied into the flat resource (list foreign keys as attributes); a
JSON:API document nested inside a larger hash is flattened in place but its own `links` / `included`
are dropped; error responses are unaffected.

### Fixed
- **Developers can use their own serializer.** `render_ok(data: ListingSerializer.new(listing).serializable_hash)`
  (jsonapi-serializer, fast_jsonapi, Blueprinter `render_as_hash`, AMS, plain hashes) is passed through
  unchanged. Previously, when `config.serializer` was set it was called on every `data:` value, including
  already-serialized Hashes, which raised or mangled the response.
- Passing a serializer instance (`ListingSerializer.new(listing)`) now uses its `#serializable_hash`
  instead of `#as_json`, which dumped the wrapped record's instance variables.

### Changed (behaviour)
- `config.serializer` is no longer called for `Hash`, `Array`, `Exception`, `ActiveModel::Errors` or
  scalar values (String, Numeric, Symbol, true/false, Time, Date). It still receives ActiveRecord
  models/relations and other objects.
- An `Array` is serialized element by element, so with `config.serializer` set each model in the array
  is passed to it individually instead of the whole array being passed once.

## [2.2.0] — Security hardening

Fixes from an independent security assessment of 2.1.3. Upgrade notes are at the bottom.

### Security
- **Install generator code injection (CWE-94).** Keys entered for `default_meta` were written
  unescaped into `config/initializers/respondo.rb`, which Rails executes on boot. Keys are now
  validated (`/\A[a-z_][a-z0-9_]*\z/i`) and emitted through a safe literal. Project name is
  single-lined. An existing initializer is backed up to `respondo.rb.bak` instead of silently overwritten.
- **Excessive data exposure.** New `config.strict_serialization` raises
  `Respondo::UnsafeSerializationError` when a raw ActiveRecord model/relation is passed without a
  serializer; otherwise a one-time warning is logged per model class. README now leads with
  allow-listed output.
- **`meta` can no longer spoof `request_id` / `timestamp`.** They are applied after all
  caller/default meta, string-keyed meta is normalised so no duplicate keys appear.
- **Redirect helpers** accept `location:` and send a real `Location` header. Targets are limited
  to relative paths / same host (`allow_other_host: true` to opt out); CR/LF, protocol-relative and
  non-http(s) targets are rejected.
- **Unbounded collections.** New `config.max_collection_size` (default `nil`, i.e. unchanged) raises
  `Respondo::CollectionTooLargeError`; relations are capped in SQL with `LIMIT max+1`.
- README `rescue_from` example no longer returns `e.message` to clients.

### Fixed
- `camelize_keys` no longer silently drops a value when two keys collapse to the same camelCase
  name (`user_id` + `userId`); colliding keys are left unchanged.
- `meta: nil` no longer raises `NoMethodError` in every code-setting helper.
- Helpers no longer depend on ActiveSupport's `#try`, so manual inclusion outside Rails works.
- `render_im_a_teapot` crashed on Rack 2.x ("Unrecognized status code :im_a_teapot", found by running a real Rails 6.1 app against every helper); it now falls back to the number 418 when Rack has no symbol for it.
- Rack 3.1+ deprecation warnings: `render_payload_too_large` now uses `:content_too_large` when Rack knows it, and `render_not_extended` sends the number 510 (Rack deprecated the `:not_extended` symbol). Found by running the demo app on Rails 8.1.
- `render_unprocessable` picks `:unprocessable_content` or `:unprocessable_entity` depending on the
  installed Rack (older Rack rejects the new name).
- Generator no longer uses Ruby 3-only endless method definitions.

### Removed (breaking)
- `render_continue`, `render_switching_protocols`, `render_processing`, `render_early_hints`.
  1xx statuses are interim protocol responses; sending a JSON body with them can desync clients and
  proxies. Use a normal 2xx helper, or Rails' `head`/`send_early_hints`.

### Changed (breaking)
- Caller-supplied `meta: { timestamp: ... }` is now ignored (the server timestamp always wins).

### Upgrading from 2.x
1. Replace any use of the four 1xx helpers.
2. If you relied on overriding `meta[:timestamp]`/`meta[:request_id]`, put your value under a different key.
3. Recommended: set `config.strict_serialization = true` and a `config.max_collection_size`.
4. Redirect helpers: pass `location:` instead of `meta: { redirect_url: ... }`.

## [2.1.3] — Docs & Dependency Updates

### Changed
- README updated (add a one-line summary of what you changed)
- Development dependencies updated to patched versions, fixing CVEs in
  `concurrent-ruby`, `erb` and `rails-html-sanitizer`. These are test-only
  dependencies, so there is no change to the gem's runtime behavior.

## [2.1.2] — Code Quality & Test Coverage

### Fixed

#### `controller_helpers.rb` — `render_success` and `render_error` made private
Previously `render_success` and `render_error` were public methods, meaning any
controller could call them directly — bypassing the semantic named helpers
(`render_ok`, `render_created`, `render_forbidden`, etc.) and undermining the
gem's design intent.

**Before (public — bypassable):**
```ruby
# Any controller could do this, skipping semantic intent entirely
render_success(data: @user, status: :created)
render_error(message: "bad", status: :not_found)
```

**After (private — enforced through named helpers only):**
```ruby
# Correct usage — callers must use the named helpers
render_created(data: @user)
render_not_found(message: "User not found")
```

**Why:** The named helpers encode the correct HTTP status code, default
message, and meta code for each scenario. Allowing direct calls to
`render_success` / `render_error` lets callers set arbitrary status/code
combinations that break the consistency guarantee.

**Migration:** Replace any direct `render_success` / `render_error` calls in
your controllers with the appropriate named helper. All named helpers remain
public and their signatures are unchanged.

---

#### `response_builder.rb` — replaced `defined?(Time.current)` with `Time.respond_to?(:current)`
The original guard used Ruby's `defined?` keyword to check for Rails'
`Time.current`. However, `defined?(Time.current)` always returns `"method"`
as long as the `Time` constant exists — making the `else` branch permanently
unreachable even in non-Rails environments.

**Before (broken guard — else branch unreachable):**
```ruby
def current_timestamp
  if defined?(Time.current)   # always truthy — else never runs
    Time.current.iso8601
  else
    Time.now.utc.iso8601      # dead code
  end
end
```

**After (correct guard — both branches reachable):**
```ruby
def current_timestamp
  if Time.respond_to?(:current)   # false outside Rails
    Time.current.iso8601
  else
    Time.now.utc.iso8601           # correctly used in plain Ruby
  end
end
```

**Why:** `respond_to?` correctly returns `false` in plain Ruby environments
where ActiveSupport is not loaded, allowing the `Time.now.utc` fallback to
actually execute. Behaviour in Rails is identical since `Time.respond_to?(:current)`
returns `true` when ActiveSupport is present.

---

#### `install_generator.rb` — blank `api_version` no longer writes empty key to initializer
Previously, if a user entered a blank api_version at the prompt, the generator
would write `api_version: ""` into the initializer's `default_meta` block —
a meaningless empty string that would be sent in every API response.

**Before (wrote empty key):**
```ruby
meta = { "api_version" => @cfg[:api_version] }.merge(@cfg[:default_meta])
# If api_version is "" → writes: api_version: ""
```

**After (omits blank api_version):**
```ruby
meta = @cfg[:default_meta].dup
meta["api_version"] = @cfg[:api_version] unless @cfg[:api_version].to_s.empty?
# If api_version is "" → key is cleanly omitted
# If no extra meta either → writes: config.default_meta = {}
```

**Why:** An empty `api_version` key adds noise to every response's meta block
with no value. The generator now omits it cleanly, and the previously
unreachable `config.default_meta = {}` branch is now correctly written when
both `api_version` is blank and no extra meta fields were added.

---

### Changed

#### Test coverage improved from 97.92% → 100%
All previously uncovered branches are now exercised:

| File | Branch previously missed | Fix |
|------|--------------------------|-----|
| `controller_helpers.rb` | `extract_errors` — `ActiveModel::Errors`, `Array`, `String`, and unknown-type paths | Added `send(:extract_errors, ...)` specs |
| `response_builder.rb` | `else` branch of `current_timestamp` (non-Rails fallback) | Fixed guard + added branch specs |
| `install_generator.rb` | `if meta.empty?` branch in `build_content` | Fixed generator logic + added spec |
| `serializer.rb` | `serialize_record` — `elsif respond_to?(:to_h)` and `else` (bare record) | Added `serialize_record` branch specs |

---

## [2.1.1] — Bug Fix

### Fixed

#### `render_no_content` — status mismatch corrected
Previously `render_no_content` was sending `status: :ok` (200) while setting
`code: 204` in the meta block. This meant the HTTP response status was 200
but the meta claimed 204 — inconsistent and misleading to clients.

**Before (buggy):**
```ruby
def render_no_content(message: "Deleted successfully", meta: {}, pagination: nil)
  render_success(data: nil, message: message, meta: meta, pagination: pagination, code: 204, status: :ok)
  #                                                                                          ^^^^^^^^^^
  #                                                                                          wrong — sends 200
end
```

**After (fixed):**
```ruby
def render_no_content(message: "Deleted successfully", meta: {}, pagination: nil)
  render_success(data: nil, message: message, meta: meta, pagination: pagination, code: 204, status: :no_content)
  #                                                                                          ^^^^^^^^^^^^^^^^^^
  #                                                                                          correct — sends 204
end
```

**Why body is kept:** HTTP spec discourages a body on 204 but does not
strictly forbid it. Respondo keeps the JSON body so FE clients can display
the `message` field on delete confirmations. Rails and all major HTTP clients
(Axios, Fetch, OkHttp) handle this correctly.

**Migration:** No changes needed — method signature is identical. If you were
relying on the incorrect 200 status in tests, update your assertions to
expect 204.

### Changed

#### `respondo.gemspec` — corrected `bug_tracker_uri`
A stray `auditron/` path segment was present in the `bug_tracker_uri` metadata
field, producing a broken link on RubyGems.

**Before:**
```ruby
"bug_tracker_uri" => "#{spec.homepage}/auditron/issues"
```

**After:**
```ruby
"bug_tracker_uri" => "#{spec.homepage}/issues"
```

#### `response_builder.rb` — removed stale commented-out code
A dead `build_meta` implementation was left commented out from a previous
refactor. Removed to keep the file clean and readable.

---

## [2.1.0] — Interactive Install Generator

### Added

#### `rails generate respondo:install` — interactive setup wizard
A new generator that walks developers through configuration interactively at
install time, writing a fully commented `config/initializers/respondo.rb` so
they never have to read the README to get started.

**Usage:**
```bash
rails generate respondo:install
```

**What the wizard collects:**

| Prompt | Config written |
|--------|---------------|
| Project / app name | Comment header in initializer |
| API version | Auto-added to `config.default_meta` |
| Default success message | `config.default_success_message` |
| Default error message | `config.default_error_message` |
| Include request ID? | `config.include_request_id` |
| Camelize keys? | `config.camelize_keys` |
| Extra global meta fields | `config.default_meta` (merged with api_version) |
| Custom serializer stub? | Commented example added to initializer |

**Example output — `config/initializers/respondo.rb`:**
```ruby
# frozen_string_literal: true

# Respondo initializer — MyApp
# Generated by: rails generate respondo:install
# Respondo version: 2.1.0

Respondo.configure do |config|

  # ── Messages ─────────────────────────────────────────────────────────
  config.default_success_message = "Success"
  config.default_error_message   = "Something went wrong"

  # ── Request ID ───────────────────────────────────────────────────────
  config.include_request_id = true

  # ── Key Format ───────────────────────────────────────────────────────
  config.camelize_keys = true

  # ── Global Meta ──────────────────────────────────────────────────────
  config.default_meta = {
    api_version: "v1",
    platform: "mobile"
  }

  # ── Custom Serializer ────────────────────────────────────────────────
  # config.serializer = ->(obj) { MySerializer.new(obj).as_json }

end
```

**Generator file location:**
```
lib/generators/respondo/install/install_generator.rb
```

Rails auto-discovers this path — no manual require needed. Re-running the
generator overwrites the existing initializer with fresh answers.

---

## [2.0.0] — Full HTTP Coverage

### Breaking Changes

#### Pagination API completely redesigned
The old approach auto-detected Kaminari, Pagy, and WillPaginate collections and
extracted pagination metadata silently. This was over-engineered — Respondo is a
**response formatter**, not a pagination library.

**Before (1.x):**
```ruby
# Kaminari / WillPaginate — auto-detected from collection
render_ok(data: @users)

# Pagy — required a separate pagy: argument
render_ok(data: @users, pagy: @pagy)

# Suppress pagination
render_ok(data: @users, pagination: false)
```

**After (2.x):**
```ruby
# All libraries — you build the hash, Respondo places it in meta
render_ok(
  data:       @users,
  pagination: {
    current_page: @users.current_page,
    per_page:     @users.limit_value,   # Kaminari
    total_pages:  @users.total_pages,
    total_count:  @users.total_count,
    next_page:    @users.next_page,
    prev_page:    @users.prev_page
  }
)

# No pagination — just omit the param
render_ok(data: @user)
```

**Why:** The caller already has the paginated data in hand. Building the hash
themselves is one extra step, but it makes the behavior completely explicit,
works with any library (or no library), and removes a hidden dependency from
the gem's internals.

**Migration steps:**
1. Delete any `pagy:` arguments — replace with `pagination: { ... }` hash
2. Delete any `pagination: false` arguments — just omit `pagination:` instead
3. Remove `pagination.rb` from your gem if you vendored it

#### `render_success` signature change
- `pagy:` parameter removed
- `pagination:` parameter type changed from `Boolean` → `Hash | nil`

**Before:** `render_success(data:, message:, meta:, code:, pagy:, pagination: Boolean, status:)`  
**After:** `render_success(data:, message:, meta:, code:, pagination: Hash | nil, status:)`

---

### Added

#### 1xx — Informational helpers (all new)
These return a JSON body for API consistency. Note that 1xx responses are
protocol-level and most HTTP clients will not receive them as normal responses.

| Helper | Code |
|--------|------|
| `render_continue` | 100 |
| `render_switching_protocols` | 101 |
| `render_processing` | 102 |
| `render_early_hints` | 103 |

#### 2xx — Additional success helpers
| Helper | Code |
|--------|------|
| `render_non_authoritative` | 203 |
| `render_reset_content` | 205 |
| `render_already_reported` | 208 |
| `render_im_used` | 226 |

#### 3xx — Redirect helpers (all new)
Pass the target URL via `meta: { redirect_url: "..." }`.

| Helper | Code |
|--------|------|
| `render_multiple_choices` | 300 |
| `render_moved_permanently` | 301 |
| `render_found` | 302 |
| `render_see_other` | 303 |
| `render_not_modified` | 304 |
| `render_temporary_redirect` | 307 |
| `render_permanent_redirect` | 308 |

#### 4xx — Additional client error helpers
| Helper | Code |
|--------|------|
| `render_proxy_auth_required` | 407 |
| `render_length_required` | 411 |
| `render_payload_too_large` | 413 |
| `render_uri_too_long` | 414 |
| `render_range_not_satisfiable` | 416 |
| `render_expectation_failed` | 417 |
| `render_im_a_teapot` | 418 |
| `render_misdirected_request` | 421 |
| `render_failed_dependency` | 424 |
| `render_too_early` | 425 |
| `render_upgrade_required` | 426 |
| `render_precondition_required` | 428 |
| `render_request_header_fields_too_large` | 431 |
| `render_unavailable_for_legal_reasons` | 451 |

#### 5xx — Additional server error helpers
| Helper | Code |
|--------|------|
| `render_http_version_not_supported` | 505 |
| `render_variant_also_negotiates` | 506 |
| `render_insufficient_storage` | 507 |
| `render_loop_detected` | 508 |
| `render_not_extended` | 510 |
| `render_network_authentication_required` | 511 |

#### `pagination:` on all 2xx and 3xx helpers
Previously only `render_ok` exposed a pagination parameter. Now every 2xx and
3xx helper accepts `pagination: Hash | nil` so you can include pagination meta
from any success response type, not just 200.

---

### Removed

- `pagination.rb` — entire file deleted. Auto-detection of Kaminari, Pagy, and
  WillPaginate is no longer part of the gem. Respondo has zero pagination
  library dependencies.
- `pagy:` parameter from `render_success` and `render_ok`
- `pagination: Boolean` flag — no longer needed since passing `nil` (the default)
  simply omits the key from meta

---

### Stats

| | v1.0.0 | v2.0.0 |
|---|---|---|
| Total helpers | 7 | 57 |
| HTTP codes covered | 13 | 52 |
| Files | 7 | 6 (pagination.rb removed) |
| Pagination gem dependencies | 3 (optional) | 0 |

---

## [1.0.0] — Production Ready

### Breaking Changes
- `render_error` and all error helpers (`render_bad_request`, `render_unauthorized`,
  `render_forbidden`, `render_not_found`, etc.) — removed `status` as a public
  parameter; status is now derived internally and can no longer be overridden by callers
- All error helpers now accept `meta: {}` — allows per-call meta injection
  (previously only `render_success` and success helpers supported this)

### Added
- `meta: {}` parameter on all error helpers — pass per-request meta such as
  `api_version`, `env`, `region` directly at the call site
- `config.default_meta` — static key-value pairs merged into every response's
  meta block automatically (e.g. `{ api_version: "v1", platform: "api" }`)
- Deterministic meta key ordering — `request_id` → `timestamp` → `default_meta`
  → caller `meta` → `code` → `status`

### Fixed
- Error helper `code:` values were strings (e.g. `"404"`) while success helpers
  used integers — all codes are now consistently integers across all helpers
- Trailing commas removed from `render_service_unavailable` and
  `render_gateway_timeout` signatures
- `render_no_content` had mismatched `status: :ok` (200) with `code: 204` in
  meta — now consistent
- Caller-supplied `meta` could previously override system fields (`timestamp`,
  `request_id`) — system fields are now always authoritative

---

## [0.1.0] — Initial Release

### Added
- Standardized JSON response structure: `success`, `message`, `data`, `meta`
- `render_success` — 200 OK with optional data, message, meta, pagy
- `render_error` — 422 default with field errors, machine-readable code
- Convenience helpers: `render_unauthorized`, `render_forbidden`, `render_not_found`, `render_server_error`, `render_created`, `render_no_content`
- Auto-serialization: ActiveRecord, Relation, ActiveModel::Errors, Hash, Array, Exception
- Pagination meta: Kaminari, Pagy, WillPaginate — auto-detected, no extra code
- `camelize_keys` config — snake_case → camelCase for Flutter/JS clients
- `include_request_id` config — adds Rails request ID to every meta block
- Custom serializer hook — plug in ActiveModelSerializers, Blueprinter, Panko, etc.
- Railtie — auto-includes into ActionController::Base and ActionController::API
- Zero hard dependencies — Rails, Kaminari, Pagy are all optional
