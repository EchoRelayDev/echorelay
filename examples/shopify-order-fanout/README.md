# Send a paid Shopify order to accounting and fulfilment

Shopify sends one `orders/paid` webhook. Your accounting system wants totals, tax and line
prices, and your fulfilment partner wants an address and a list of SKUs. This example checks that
Shopify signed the request, reshapes the order for each of them, and delivers both.

EchoRelay is a managed runtime for custom API integrations. A sender calls an endpoint, and
EchoRelay reshapes the request and delivers it to one or more targets. Endpoints are grouped into a
line, which is one version of your API.

| | Accounting | Fulfilment |
|---|---|---|
| Order | `reference` | `orderNumber` |
| Gets | totals, tax, customer email, priced lines | shipping address, SKUs and quantities |
| If it is down | retried, then held for retry | retried, then held for retry |

The two deliveries are independent. When accounting is down, fulfilment still gets the order, and
only the accounting delivery waits.

An order for a digital product has no shipping address. Those fields are marked `optional` in the
mapping, so the order still goes to both targets, and fulfilment gets an empty `shipTo`.

## What you need

- An EchoRelay project, and a management token for it with the `read` and `config` scopes. You
  create one under **Management tokens** in the project's settings.
- Two HTTPS addresses that accept a JSON `POST` with a bearer key. An HTTP mocking service is
  enough to try it, and one that lets you choose the status code lets you watch a failure too.
- `curl` and `python3`.

You don't need a Shopify store to run it: `run.sh` signs `order-paid.json` the way Shopify does.

```sh
export API_HOST=https://api.echorelay.dev
export API_TOKEN=er_mcp_...
export PROJECT_SLUG=your-project
export SHOPIFY_WEBHOOK_SECRET=any-test-value

export ACCOUNTING_URL=https://accounting.example/invoices
export ACCOUNTING_API_KEY=...
export FULFILMENT_URL=https://fulfilment.example/orders
export FULFILMENT_API_KEY=...
```

## Run it

```sh
./setup.sh   # saves the credentials, dry-runs both mappings, publishes the endpoint
./run.sh     # sends a badly signed order, then a good one, and prints both deliveries
```

The first request is refused with a `401`, because its signature doesn't match the body. The
second is accepted, and `run.sh` waits until each target has a delivery receipt.

## When a target is down

Make the accounting address answer `503` and run `./run.sh` again. After three attempts, spread over
about 15 seconds, accounting shows `failed` and its delivery is held for retry (the dead-letter
queue). Fulfilment shows `delivered`.

Three attempts keep the example quick. Before you connect a real store, raise `maxAttempts` on both
targets so a longer outage is retried for you.

Once accounting answers `200` again, replay what is held with the request ID `run.sh` printed:

```sh
./replay.sh <requestId>
```

Only the held delivery is sent again. Fulfilment already has the order and gets nothing new. A
replay uses credits like any other delivery.

## Connect a real store

1. Find the secret your store signs webhooks with. Shopify shows it next to the webhooks in the
   admin, and for an app it is the app's client secret.
2. If you already ran `setup.sh` with a test value, open the `shopify-webhook-secret` credential in
   your project and replace the value with this secret. Otherwise run `setup.sh` with it as
   `SHOPIFY_WEBHOOK_SECRET`.
3. In Shopify, add a webhook for the order payment event in JSON format, with this address:
   `https://<your-project>.echorelay.cloud/shopify-orders/orders-paid`

The endpoint uses the **Custom (HMAC)** sender signature: header `X-Shopify-Hmac-Sha256`,
SHA-256, base64. Shopify sends no API key, and with a sender signature it doesn't need one.

Shopify can send the same webhook more than once. Use the order reference in each target to
recognise an order it already has.

## Let an agent do it

Connect your agent to `https://mcp.echorelay.dev` and run `setup.sh` first, so the secrets are
already saved and never pass through the conversation. Then give it this:

```text
In my EchoRelay project, the line "shopify-orders" has an endpoint "orders-paid" that delivers to
"accounting" and "fulfilment".

1. Use list_dlq to find deliveries held for retry, and group them by target and failureCode.
2. For each group, use get_receipts on one request and tell me what the target answered.
3. Tell me what to fix on the target's side. Wait until I say it is fixed.
4. Replay them with retry_dlq_entry, one first. If its receipt says delivered, do the rest.

Don't change the endpoint and don't discard anything.
```
