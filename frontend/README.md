# Climate Recovery Assistant Frontend

Production-focused React, Vite, TypeScript, and Tailwind frontend for disaster recovery coordination.

## Setup

1. Run `npm install`.
2. Copy `.env.example` to `.env.local`.
3. Set `VITE_API_BASE_URL` to the backend origin (defaults to `http://localhost:8000`).
4. Run `npm run dev`.

## Routes

- `/` — recovery intake
- `/case/:caseId` — recovery dashboard
- `/case/demo` — local visual preview; does not call or represent a live backend

## API contract

All requests are centralized in `src/api/recoveryApi.ts` and retain the specified endpoints: `POST /case`, `GET /case/:id`, `GET /case/:id/audit`, and `POST /case/:id/step`. Intake uses multipart `FormData` without manually setting a content type. Case and audit hooks poll every 3 seconds and clear their intervals on unmount.

Backend authentication, CORS, accepted file limits, and the final event strings must still be confirmed and tested with the backend team.
