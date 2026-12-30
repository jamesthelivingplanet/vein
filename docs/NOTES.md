# Blood gotchas hit while building Vein (compiler 0.0.26)

A short, honest list. Each one cost a few minutes.

- **`blood check` skips code no test reaches.** A whole untested module "passed" check and then failed
  to build. Write the test first, or run `blood build`.
- **Route ids must be unique.** Registering two routes with the same id is not caught until the router
  is compiled, which in tests shows up as a `500` carrying `RouteConflict.DuplicateRouteId`.
- **`std.sys.Random.Fixed` returns the same bytes on every call** and **`Clock.Fixed` is always 0.**
  Anything that must be unique in tests (message ids, claim ids) therefore carries a counter or an
  attempt number as well as random bytes, and the store takes `now` as a parameter instead of reading
  a clock.
- **No `chmod` in the effect-free std.** File modes come from `std.sys.AtomicFile.create(path, 0o600)`
  (temp file, fsync, rename), folders from `std.sys.Fs.create_dir_mode(path, 0o700)`. The database file
  is created empty with mode 0600 *before* SQLite opens it, so SQLite and its `-wal` file inherit it;
  the 0700 data folder protects it either way.
- **`try` wraps exactly one error type.** A function failing with `ToolFail` and `sql.Error` cannot be
  `try`'d into a `Result`; tests use `try { f()?; 0 } catch { ToolFail { status, .. } => ..., e => fail e }`.
- **`sql.Error` is an enum**, so it cannot be matched with a struct pattern (`sql.Error { .. }`).
- **`??` on a borrowed `Option` field yields a view** that "escapes"; write `row.field.clone() ?? ...`.
- **No `+` on `str`:** interpolate (`"${a}${b}"`) or `push`. **`\$` is not an escape:** write `$$` for a
  literal dollar. **No `.to_lowercase()`:** it is `.lower()`.
- **`dbg()` output is not shown for passing tests.** To see a value, assert on it and read the failure.
- **Moving an `Option<str>` out of a borrowed parameter** needs `.clone()` (`Some(inbox.clone())`).
- **A `@derive(Copy)` attribute next to another `@derive`** must be merged: `@derive(sql.Row, Copy)`.
- **The serve tick works** (see the proof in the spec): `http.ServeOptions { tick_ms: .Some(30000) }` and
  a closure passed to `http.serve_on_signals`; it shares the handlers' database connection and can
  capture locals. Vein wakes every 30 seconds and does real work only when a sweep is due.
- **A body over `max_body` gets the server's own plain-text `413`**, not Vein's JSON one. Vein sets
  `max_body` to 15 MiB plus 64 KiB so its own checks answer for everything near the limit.
- **Shell, not Blood:** an apostrophe inside `"${VAR:?message}"` broke `scripts/smoke.sh`; keep the message plain.
- **A commit guard** in this environment rejects anything resembling a real host or private name, so
  the docs use `vein.example.com` and generic role names as placeholders.
