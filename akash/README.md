# Akash deploy — Climate Recovery Assistant

These steps are **manual**. They are **not scriptable by Cursor**.
Shresth runs them himself in the Akash Console (recommended) or CLI.

Goal: get `{provider_url}/health` → `{"status":"ok","case_id":"demo"}`.

---

## 0. Build the image locally first

From the repo:

```bash
cd backend
docker build -t climate-recovery-assistant:latest .
docker run --rm -p 8000:8000 climate-recovery-assistant:latest
# other terminal:
curl -s http://localhost:8000/health
# → {"status":"ok","case_id":"demo"}
```

Confirm that before touching Akash.

---

## 1. Install Akash CLI — or skip it and use the Console

**Recommended for speed today:** use the web console and skip the CLI entirely.

- Console: https://console.akash.network

**Optional CLI** (only if you prefer terminal workflows):

```bash
# macOS
brew tap akash-network/tap
brew install akash

# or follow current docs:
# https://akash.network/docs/getting-started/quickstart/
akash version
```

---

## 2. Create / fund a wallet (AKT or USDC)

In https://console.akash.network :

1. Create or import a wallet.
2. Fund it with **AKT** (or **USDC** if the console path you use supports it).
3. Keep enough for escrow + the bid you will accept.

Without funded escrow, providers will not keep your deployment running.

---

## 3. Docker build + push to a registry Akash can pull

Providers pull a **public** (or credentialed) image. Docker Hub is fine.

```bash
cd backend

# Tag for your registry account
export DOCKERHUB_USER=YOUR_DOCKERHUB_USER
docker build -t ${DOCKERHUB_USER}/climate-recovery-assistant:latest .
docker login
docker push ${DOCKERHUB_USER}/climate-recovery-assistant:latest
```

Edit [`deploy.yaml`](./deploy.yaml) and replace:

```yaml
image: docker.io/YOUR_DOCKERHUB_USER/climate-recovery-assistant:latest
```

with your real tag.

---

## 4. Submit `deploy.yaml` via Console, review bids, accept one

1. Open https://console.akash.network → **Deploy** / **Create Deployment**.
2. Upload or paste `akash/deploy.yaml`.
3. Set escrow / deposit when prompted.
4. Wait for **provider bids**.
5. Review price / region / audited providers.
6. **Accept one bid**.

If the placeholder `amount: 1000` (uakt) gets zero bids, raise it in `deploy.yaml` and redeploy — it needs a real bid price once escrow is funded.

---

## 5. Get the assigned provider URL

After the lease is active, the console shows the provider endpoint
(hostname / URI for port `8000`). Copy it — that is `{provider_url}`.

---

## 6. Confirm the mock service is live

```bash
curl -s "{provider_url}/health"
# → {"status":"ok","case_id":"demo"}
```

If the URL is HTTPS with a custom host, use that host as-is from the console.

---

## 7. FALLBACK — if bidding / escrow stalls

**Do not burn the last hour debugging Akash.**

If escrow, bidding, or lease creation stalls:

1. Screen-record the Console flow up to the point it stalls
   (wallet → upload SDL → bid screen / error).
2. That recording is an **acceptable submission fallback** per the team's plan.

Ship the Pomerium demo + the recording rather than missing the deadline.
