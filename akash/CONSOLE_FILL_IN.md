# Fill this into Akash Console → "Configure your deployment"

Use either **Upload SDL** (`akash/deploy.yaml`) or fill the form fields below.

## Console form values

| Field | Value |
|-------|--------|
| **Name your deployment** | `climate-recovery-assistant` |
| **Runtime / Docker image** | `ghcr.io/2006-sk/climate-recovery-assistant:latest` |
| **Expose Ports** | Container `8000` → expose as `80` (global / public) |
| **CPU** | `1` vCPU (matches Console default) |
| **Memory** | `2` GiB |
| **Storage** | `10` GiB |
| **Confidential / RAM / Persistent storage** | leave **off** for the demo |

### Environment Variables (click Environment Variables → add)

| Key | Value |
|-----|--------|
| `OFFLINE_MODE` | `1` |
| `DB_PATH` | `/app/cases.db` |
| `UPLOAD_DIR` | `/app/uploads` |

Optional later (do **not** paste into a public SDL file — set only in Console secrets):

| Key | Value |
|-----|--------|
| `ANTHROPIC_API_KEY` | your key from `backend/.env` |
| `OFFLINE_MODE` | `0` (if you set the API key) |

## After "Request quotes"

1. Accept a bid from a provider with a good success rate.
2. Open the lease → copy the public URL (port 80).
3. Test:

```bash
curl -s "http://<PROVIDER_HOST>/health"
# → {"status":"ok","case_id":"demo"}
```

## Image build

Docker is not installed on this Mac, so the image is built by GitHub Actions and
pushed to GHCR when you push the `backend` branch:

- Workflow: `.github/workflows/akash-image.yml`
- Image: `ghcr.io/2006-sk/climate-recovery-assistant:latest`

The package must be **public** so Akash providers can pull it (see README step).
