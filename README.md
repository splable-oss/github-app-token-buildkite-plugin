# GitHub App Token Buildkite Plugin

Mints a short-lived GitHub App installation token for one step, from an AWS
Lambda function the agent is allowed to invoke, and exports it as
`GITHUB_TOKEN`.

The step never holds the App's private key, and asks for only the permissions
it needs. Which tokens an agent can obtain is decided by IAM - which functions
its role may invoke - and by what each function agrees to mint, not by the
pipeline.

## Example

```yaml
steps:
  - command: gh release create v1.2.0 --generate-notes
    plugins:
      - splable-oss/github-app-token#v1.0.0:
          permissions:
            contents: write
```

The token lasts as long as GitHub's installation tokens do, an hour. A
variable whose name ends in `_TOKEN` is redacted from build logs by the agent's
default `redacted-vars`.

## Configuration

| Option | Default | |
| - | - | - |
| `permissions` | none - required | GitHub permission names to levels, such as `{contents: read, pull_requests: write}`. A step asking for nothing is an error rather than getting the widest scope the function mints. |
| `function` | the agent's `github-token-function` tag | The Lambda function's name or ARN. |
| `variable` | `GITHUB_TOKEN` | Where to export the token. |

Tagging each agent fleet with the function it may invoke keeps steps the same
across fleets:

```sh
buildkite-agent start --tags "github-token-function=my-read-only-minter"
```

The tag is configuration, not authorisation: a step that names another
function can invoke it only if the agent's IAM role allows
`lambda:InvokeFunction` on it.

## The function

The plugin invokes the function with the permissions the step asked for:

```json
{"permissions": {"contents": "read"}}
```

and expects either a token:

```json
{"token": "ghs_...", "expires_at": "2030-01-01T00:00:00Z"}
```

or a refusal, which fails the step with its reason:

```json
{"error": "this function does not mint contents:write"}
```

What the function does is up to you. A typical one holds the App's private key
(in Secrets Manager or SSM Parameter Store), signs a JWT, and calls
[`POST /app/installations/{id}/access_tokens`](https://docs.github.com/en/rest/apps/apps#create-an-installation-access-token-for-an-app)
with the requested permissions - after checking them against its own
allowlist, so that one function per trust level (read-only for pull request
builds, write for `main`) bounds what each fleet can obtain.

## Requirements

On the agent:

* the AWS CLI, with credentials allowed to invoke the function
* `jq`

The hook runs on the agent, not in the step's container, so a step run with
the Docker plugin needs neither.

## How it behaves

* It is an `environment` hook, so the token exists before any plugin's
  `pre-command` hook runs, whatever order the plugins are declared in.
* `aws lambda invoke` exits 0 when the function raises, so the hook reads the
  response: a function error or a missing token fails the step with the
  function's message rather than exporting an empty variable.
* The token is written to a temporary file the hook deletes, never to the
  command line or the log.

## Developing

```sh
docker run --rm -v "$PWD:/plugin:ro" buildkite/plugin-tester:v5.0.0
docker run --rm -v "$PWD:/plugin:ro" buildkite/plugin-linter:v3.2.0 --id splable-oss/github-app-token
docker run --rm -v "$PWD:/mnt:ro" koalaman/shellcheck:stable -x hooks/environment
```

## Licence

MIT - see [LICENSE](LICENSE).
