import gleam/option.{Some}
import gleam/string
import pontil_build/config
import pontil_build/error
import pontil_build/migrate
import simplifile

pub fn starlist_fixture_test() {
  let assert Ok(content) = simplifile.read("test/fixtures/starlist.gleam.toml")
  let assert Ok(migrate.Migrated(migrated)) = migrate.migrate(content)

  assert migrated
    == replace_tail(
      content,
      "[tools.pontil_build.bundle]\nentry = \"starlist_action.gleam\"\n",
      "[tools.pontil_build.bundle.main]\nentry = \"starlist_action.gleam\"\n",
    )

  let assert Ok(cfg) = config.parse(migrated, [])
  let assert [config.Target(hook: config.Main, entry:, outfile:, ..)] =
    cfg.targets
  assert "starlist_action.gleam" == entry
  assert "starlist.cjs" == outfile
}

pub fn actions_dco_fixture_test() {
  let assert Ok(content) =
    simplifile.read("test/fixtures/actions-dco.gleam.toml")
  let assert Ok(migrate.Migrated(migrated)) = migrate.migrate(content)

  assert migrated
    == replace_tail(
      content,
      "[tools.pontil_build.bundle]\nentry = \"dco_check_action.gleam\"\n",
      "[tools.pontil_build.bundle.main]\nentry = \"dco_check_action.gleam\"\n",
    )

  let assert Ok(cfg) = config.parse(migrated, [])
  let assert [config.Target(hook: config.Main, entry:, outfile:, ..)] =
    cfg.targets
  assert "dco_check_action.gleam" == entry
  assert "dco_check.cjs" == outfile
}

pub fn every_v1_key_test() {
  let content =
    "name = \"my_action\"

[tools.pontil_build.bundle]
entry = \"my_action.gleam\"
outdir = \"dist\"
outfile = \"my_action.cjs\"
autoinstall = true
esbuild_version = \"0.28.2\"
minify = true
analyze = \"verbose\"
legal_comments = \"external\"
raw = [\"--drop:debugger\"]
"

  let assert Ok(migrate.Migrated(migrated)) = migrate.migrate(content)

  assert migrated == "name = \"my_action\"

[tools.pontil_build]
outdir = \"dist\"
autoinstall = true
esbuild_version = \"0.28.2\"
minify = true
analyze = \"verbose\"
legal_comments = \"external\"

[tools.pontil_build.bundle.main]
entry = \"my_action.gleam\"
outfile = \"my_action.cjs\"
raw = [\"--drop:debugger\"]
"

  let assert Ok(_) = config.parse(migrated, [])
}

pub fn comments_preserved_test() {
  let content =
    "name = \"my_action\"

# Bundle settings
[tools.pontil_build.bundle]
# The action entry point
entry = \"my_action.gleam\" # relative to src/
minify = false # easier to debug

[tools.glinter]
stats = true
"

  let assert Ok(migrate.Migrated(migrated)) = migrate.migrate(content)

  assert migrated == "name = \"my_action\"

[tools.pontil_build]
minify = false # easier to debug

# Bundle settings
[tools.pontil_build.bundle.main]
# The action entry point
entry = \"my_action.gleam\" # relative to src/

[tools.glinter]
stats = true
"
}

pub fn near_miss_target_keys_halt_test() {
  let content =
    "name = \"my_action\"

[tools.pontil_build.bundle]
entyr = \"my_action.gleam\"
outfle = \"my_action.cjs\"
rw = []
minify = true
"

  let assert Error(error.MigrationHalted(issues)) = migrate.migrate(content)
  assert [
      error.UnknownKey(
        "tools.pontil_build.bundle",
        "entyr",
        Some(error.SuggestKey("entry")),
      ),
      error.UnknownKey(
        "tools.pontil_build.bundle",
        "outfle",
        Some(error.SuggestKey("outfile")),
      ),
      error.UnknownKey(
        "tools.pontil_build.bundle",
        "rw",
        Some(error.SuggestKey("raw")),
      ),
    ]
    == issues
}

pub fn other_typo_moves_to_project_test() {
  let content =
    "name = \"my_action\"

[tools.pontil_build.bundle]
entry = \"my_action.gleam\"
minfy = true
outdirs = \"dist\"
"

  let assert Ok(migrate.Migrated(migrated)) = migrate.migrate(content)

  assert migrated == "name = \"my_action\"

[tools.pontil_build]
minfy = true
outdirs = \"dist\"

[tools.pontil_build.bundle.main]
entry = \"my_action.gleam\"
"

  let assert Error(error.ConfigInvalid(issues)) = config.parse(migrated, [])
  assert [
      error.UnknownKey(
        "tools.pontil_build",
        "minfy",
        Some(error.SuggestKey("minify")),
      ),
      error.UnknownKey(
        "tools.pontil_build",
        "outdirs",
        Some(error.SuggestKey("outdir")),
      ),
    ]
    == issues
}

pub fn only_project_keys_test() {
  let content =
    "name = \"my_action\"

[tools.pontil_build.bundle]
minify = false
"

  let assert Ok(migrate.Migrated(migrated)) = migrate.migrate(content)

  assert migrated == "name = \"my_action\"

[tools.pontil_build]
minify = false

[tools.pontil_build.bundle.main]
"

  let assert Ok(_) = config.parse(migrated, [])
}

pub fn mixed_bundle_is_config_error_test() {
  let content =
    "name = \"my_action\"

[tools.pontil_build.bundle]
entry = \"my_action.gleam\"

[tools.pontil_build.bundle.post]
entry = \"my_action_post.gleam\"
"

  let assert Error(error.ConfigInvalid([error.UnexpectedBundleValue("entry")])) =
    migrate.migrate(content)
}

pub fn v2_layout_unchanged_test() {
  let content =
    "name = \"my_action\"

[tools.pontil_build]
minify = false

[tools.pontil_build.bundle.main]
entry = \"my_action.gleam\"
"

  let assert Ok(migrate.Unchanged) = migrate.migrate(content)
}

pub fn no_bundle_unchanged_test() {
  let assert Ok(migrate.Unchanged) =
    migrate.migrate(
      "name = \"my_action\"\n[tools.pontil_build]\nminify = false\n",
    )
  let assert Ok(migrate.Unchanged) = migrate.migrate("name = \"my_action\"\n")
}

pub fn invalid_toml_test() {
  let assert Error(error.ConfigParseError(_)) = migrate.migrate("not toml {{{")
}

fn replace_tail(content: String, from: String, to: String) -> String {
  let assert Ok(#(head, tail)) = string.split_once(content, from)
  head <> to <> tail
}
