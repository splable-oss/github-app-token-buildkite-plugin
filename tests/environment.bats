#!/usr/bin/env bats

# The hook runs against a fake `aws` on PATH, which records the payload it was
# given and answers with whatever the test put in $BATS_TEST_TMPDIR/answer.

setup() {
  load "${BATS_PLUGIN_PATH}/load.bash"
  export TMPDIR="$BATS_TEST_TMPDIR"

  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat >"$BATS_TEST_TMPDIR/bin/aws" <<'EOF'
#!/bin/bash
# aws lambda invoke --function-name F --cli-binary-format raw-in-base64-out --payload P OUT
printf '%s\n' "$4" >"$BATS_TEST_TMPDIR/function"
printf '%s\n' "$8" >"$BATS_TEST_TMPDIR/payload"
cp "$BATS_TEST_TMPDIR/answer" "$9"
cat "$BATS_TEST_TMPDIR/invoke" 2>/dev/null || echo '{"StatusCode": 200}'
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/aws"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"

  export BUILDKITE_AGENT_META_DATA_GITHUB_TOKEN_FUNCTION="my-read-only-minter"
  export BUILDKITE_PLUGIN_GITHUB_APP_TOKEN_PERMISSIONS_CONTENTS="read"
  echo '{"token": "ghs_example", "expires_at": "2030-01-01T00:00:00Z"}' >"$BATS_TEST_TMPDIR/answer"
}

# The agent sources an environment hook, so what it exports reaches the step.
hook() {
  bash -c "source '$PWD/hooks/environment' && echo \"exported \${${1:-GITHUB_TOKEN}}\""
}

@test "exports the token the function minted" {
  run hook

  assert_success
  assert_output --partial "exported ghs_example"
  assert_output --partial "minted contents:read from my-read-only-minter, expiring 2030-01-01T00:00:00Z"
  [ "$(jq -c . "$BATS_TEST_TMPDIR/payload")" = '{"permissions":{"contents":"read"}}' ]
}

@test "keeps the underscores in GitHub's permission names" {
  export BUILDKITE_PLUGIN_GITHUB_APP_TOKEN_PERMISSIONS_PULL_REQUESTS="write"

  run hook

  assert_success
  [ "$(jq -c .permissions.pull_requests "$BATS_TEST_TMPDIR/payload")" = '"write"' ]
}

@test "refuses a step that asks for no permissions" {
  unset BUILDKITE_PLUGIN_GITHUB_APP_TOKEN_PERMISSIONS_CONTENTS

  run hook

  assert_failure
  assert_output --partial "no permissions requested"
  [ ! -e "$BATS_TEST_TMPDIR/payload" ]
}

@test "refuses when no function is named" {
  unset BUILDKITE_AGENT_META_DATA_GITHUB_TOKEN_FUNCTION

  run hook

  assert_failure
  assert_output --partial "no function to invoke"
}

@test "the step's function wins over the agent's tag" {
  export BUILDKITE_PLUGIN_GITHUB_APP_TOKEN_FUNCTION="another-function"

  run hook

  assert_success
  [ "$(cat "$BATS_TEST_TMPDIR/function")" = "another-function" ]
}

@test "exports to another variable when asked" {
  export BUILDKITE_PLUGIN_GITHUB_APP_TOKEN_VARIABLE="STATE_TOKEN"

  run hook STATE_TOKEN

  assert_success
  assert_output --partial "exported ghs_example"
}

@test "fails when the function raised, though invoke exited 0" {
  echo '{"StatusCode": 200, "FunctionError": "Unhandled"}' >"$BATS_TEST_TMPDIR/invoke"
  echo '{"errorMessage": "boom"}' >"$BATS_TEST_TMPDIR/answer"

  run hook

  assert_failure
  assert_output --partial "my-read-only-minter failed: boom"
}

@test "fails when the function refused" {
  echo '{"error": "this function does not mint contents:write"}' >"$BATS_TEST_TMPDIR/answer"

  run hook

  assert_failure
  assert_output --partial "refused: this function does not mint contents:write"
}

@test "fails when the function cannot be invoked" {
  printf '#!/bin/sh\necho "AccessDeniedException" >&2\nexit 254\n' >"$BATS_TEST_TMPDIR/bin/aws"

  run hook

  assert_failure
  assert_output --partial "could not invoke my-read-only-minter: AccessDeniedException"
}
