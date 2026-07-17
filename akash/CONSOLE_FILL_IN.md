# Fill this into Akash Console → "Configure your deployment"

**Docker image (ready):** `ghcr.io/2006-sk/climate-recovery-assistant:latest`

> **One-time:** make the package public so Akash can pull it  
> https://github.com/2006-sk/Saunax11labs/pkgs/container/climate-recovery-assistant  
> → **Package settings** → **Change visibility** → **Public**

Or skip the form and upload [`deploy.yaml`](./deploy.yaml) as the SDL.

---

## Console form — copy/paste these

| Field | Paste this |
|-------|------------|
| **Name your deployment** | `climate-recovery-assistant` |
| **Runtime / Docker image** | `ghcr.io/2006-sk/climate-recovery-assistant:latest` |
| **Expose Ports** | Port **`8000`** → as **`80`**, global/public on |
| **CPU** | `1` (leave Console default) |
| **Memory** | `2 GiB` |
| **Storage** | `10 GiB` |
| **Confidential / RAM / Persistent** | all **off** |

### Environment Variables (click → add 3 rows)

```
OFFLINE_MODE=1
DB_PATH=/app/cases.db
UPLOAD_DIR=/app/uploads
```

Do **not** put API keys in a public SDL. If you want live LLM later, add
`ANTHROPIC_API_KEY` only in the Console env UI and set `OFFLINE_MODE=0`.

---

## Then

1. Click **Request quotes**
2. Accept a bid
3. Curl the provider URL:

```bash
curl -s "http://<PROVIDER_HOST>/health"
# → {"status":"ok","case_id":"demo"}
```
