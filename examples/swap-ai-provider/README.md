# Swap the AI provider behind your app

Your app sends `POST /generate` and reads `imageUrl` from the reply. Which provider draws the
image is configuration you publish, so you can move from one to another, and back, while the
app keeps sending the same request.

EchoRelay is a managed runtime for custom API integrations. Your app calls an endpoint, and
EchoRelay reshapes the request and sends it to a target, here the provider. Endpoints are grouped
into a line, which is one version of your API.

The two providers in this example use different field names, size values and reply shapes:

| | Your app | Provider A | Provider B |
|---|---|---|---|
| Image size | `"size": "landscape"` | `"size": "1536x1024"` | `"aspect_ratio": "3:2"` |
| Prompt | `prompt` | `prompt` | `input.prompt` |
| Where the image is | `imageUrl` | `data[0].url` | `output[0]` |

Each target carries two mappings. The outgoing mapping writes the provider's request, and the
answer mapping turns the provider's reply into the one your app already reads.

## What you need

- An EchoRelay project, and a management token for it with the `read` and `config` scopes. You
  create one under **Management tokens** in the project's settings.
- Two HTTPS addresses that accept a JSON `POST` with a bearer key. To try the swap without a
  provider account, point both at an HTTP mocking service and have them answer with
  `provider-a.answer.json` and `provider-b.answer.json`.
- `curl` and `python3`.

```sh
export API_HOST=https://api.echorelay.dev
export API_TOKEN=er_mcp_...
export PROJECT_SLUG=your-project

export PROVIDER_A_URL=https://provider-a.example/v1/images
export PROVIDER_A_API_KEY=...
export PROVIDER_B_URL=https://provider-b.example/v1/predictions
export PROVIDER_B_API_KEY=...
```

To use a provider you already have, change the mappings in `endpoint.json` and `swap-to-b.json`
to the field names in its API reference. Each script dry-runs them first and stops, before anything
is published, if a mapping fails on the sample.

## Run it

```sh
./setup.sh                      # saves both credentials, dry-runs and publishes provider A
export RELAY_API_KEY=er_live_... # the "plaintext" value setup.sh printed
./run.sh                        # {"imageUrl": "..."} from provider A

./swap.sh                       # dry-runs provider B, shows the config diff, publishes
./run.sh                        # the same request, answered by provider B

./rollback.sh                   # switches the provider B version off
./run.sh                        # provider A again
```

`run.sh` stands in for your app. It knows one address and one API key, and you won't find
either provider's name in it.

A publish or a switch takes a moment to reach your endpoint. If `run.sh` still shows the previous
provider, run it again.

## What each step does

1. **Credentials.** `setup.sh` saves each provider's key as a credential tied to that provider's
   host. The key is encrypted when it is saved, no API call returns it, and it is only sent to
   that host.
2. **Dry run.** The mappings run against `request.json` and the provider's sample answer, and you
   see the exact body the provider would get. Nothing is sent to the provider.
3. **Publish.** `swap.sh` stages provider B in the line's draft, prints the difference from what
   is live, and publishes it as a new version. Requests go to the newest active version, and
   provider A's version stays published behind it.
4. **Roll back.** `rollback.sh` switches provider B's version off, so provider A's answers again.
   Provider B's version stays published, and you can switch it back on when you're ready.

## Let an agent do it

Start from a fresh `setup.sh`, before `swap.sh`, so the provider keys are already saved and never
pass through the conversation. If you have already run the steps above, set `LINE_KEY` to a new
name, run `setup.sh` again, and use that name in the prompt.

Connect your agent to `https://mcp.echorelay.dev` and open it in this directory, because the prompt
names three of the files here. Then give it this:

```text
In my EchoRelay project, the line "swap-ai-provider" has an endpoint "generate" that sends to
provider A. Move it to provider B without changing what my app sends or receives.

1. Read the endpoint with get_endpoint and find provider B's credential with list_credentials.
2. Build a sync target for provider B using the target in swap-to-b.json, with that credential's id
   and this address: <your PROVIDER_B_URL>
3. Check it with dry_run_endpoint, using request.json as the sample and provider-b.answer.json as
   the answerSample. Show me the body provider B would receive and the reply my app would get.
4. Stage it in the line's draft with update_endpoint, then show me config_diff.
5. Wait for my yes, then publish with publish_line_draft.

If I ask you to undo it, find the active versions with list_line_versions and switch the newest one
off with switch_line_version. Tell me which version will answer before you do it.
```
