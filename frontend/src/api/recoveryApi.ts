import type {
  AuditEntry,
  AuditResponse,
  DemoEvent,
  RecoveryCase,
  RecoveryDocument,
  RecoveryTask,
  TaskStatus,
} from '../types/recovery'

const API_BASE_URL = import.meta.env.VITE_API_BASE_URL || 'http://localhost:8000'

/** Local demo role — caseworker can create, step, and read audit without Pomerium login. */
const DEMO_ROLE = (import.meta.env.VITE_DEMO_ROLE as string) || 'caseworker'

function authHeaders(caseId?: string): HeadersInit {
  const headers: Record<string, string> = {
    'X-User-Role': DEMO_ROLE,
    'X-User-Id': caseId || 'demo-worker',
  }
  return headers
}

async function parseResponse<T>(response: Response): Promise<T> {
  if (!response.ok) {
    let message = `Request failed with status ${response.status}`
    try {
      const body = await response.json()
      message =
        typeof body.detail === 'string'
          ? body.detail
          : body.message || JSON.stringify(body.detail) || message
    } catch {
      /* non-JSON error */
    }
    throw new Error(message)
  }
  return response.json() as Promise<T>
}

/** Backend data-contract case → UI RecoveryCase */
function mapBackendCase(raw: Record<string, unknown>): RecoveryCase {
  const roadmap = (raw.roadmap as Record<string, unknown>) || {}
  const tasksRaw = (roadmap.tasks as Record<string, unknown>[]) || []
  const docsRaw = (raw.documents as Record<string, unknown>[]) || []
  const gap = typeof raw.funding_gap === 'number' ? raw.funding_gap : 0
  const contractor = 14000
  const approved = Math.max(0, contractor - gap)

  const tasks: RecoveryTask[] = tasksRaw.map((t, i) => {
    const status = mapTaskStatus(String(t.status || 'todo'))
    return {
      id: String(t.id || `t${i + 1}`),
      title: String(t.title || 'Task'),
      status,
      deadline: (t.deadline as string) || null,
      description: undefined,
      priority: status === 'blocked' ? 'high' : 'medium',
    }
  })

  const documents: RecoveryDocument[] = docsRaw.map((d, i) => {
    const url = String(d.url || '')
    const fileName = url.split('/').pop() || `${d.type || 'document'}.bin`
    return {
      id: `doc_${i + 1}`,
      file_name: fileName,
      document_type: String(d.type || 'other'),
      processing_status:
        d.extracted && Object.keys(d.extracted as object).length
          ? 'processed'
          : 'pending',
      extracted: (d.extracted as RecoveryDocument['extracted']) || {},
    }
  })

  const progress = Number(roadmap.progress_pct || 0)
  const stage =
    progress >= 80
      ? 'repairs_completed'
      : progress >= 50
        ? 'aid_approved'
        : progress >= 20
          ? 'insurance_submitted'
          : 'disaster_occurred'

  return {
    case_id: String(raw.case_id),
    family_name: String(raw.family_name || 'Family'),
    disaster_type: String(raw.disaster_type || 'wildfire'),
    roadmap: {
      progress_pct: progress,
      current_stage: stage,
      tasks,
    },
    funding_gap: {
      contractor_quote: contractor,
      insurance_approved: Math.round(approved * 0.6),
      fema_approved: Math.round(approved * 0.3),
      state_aid_approved: Math.round(approved * 0.1),
      other_aid_approved: 0,
      remaining_gap: gap,
    },
    documents,
  }
}

function mapTaskStatus(s: string): TaskStatus {
  if (s === 'todo') return 'not_started'
  if (s === 'done' || s === 'in_progress' || s === 'blocked') return s
  return 'not_started'
}

function mapAudit(caseId: string, raw: unknown): AuditResponse {
  const list = Array.isArray(raw) ? raw : []
  const entries: AuditEntry[] = list.map(
    (e: Record<string, unknown>, i: number) => ({
      id: `a_${i}_${String(e.timestamp || i)}`,
      timestamp: String(e.timestamp || new Date().toISOString()),
      actor: (['agent', 'caseworker', 'family', 'system'].includes(String(e.actor))
        ? e.actor
        : 'system') as AuditEntry['actor'],
      action: String(e.action || 'event'),
      resource: String(e.resource || `case/${caseId}`),
      status: 'info' as const,
      details: undefined,
    }),
  )
  // Backend stores newest last; UI shows newest first.
  return { case_id: caseId, entries: entries.slice().reverse() }
}

export async function createCase(formData: FormData) {
  // Backend expects multipart fields: family_name, disaster_type, files[]
  const normalized = new FormData()
  const family = formData.get('family_name')
  const disaster = formData.get('disaster_type')
  if (family) normalized.append('family_name', String(family))
  if (disaster) normalized.append('disaster_type', String(disaster))
  for (const [key, value] of formData.entries()) {
    if (key === 'family_name' || key === 'disaster_type') continue
    if (value instanceof File && value.size > 0) {
      normalized.append('files', value, value.name)
    }
  }

  const response = await fetch(`${API_BASE_URL}/case`, {
    method: 'POST',
    body: normalized,
    headers: authHeaders(),
    credentials: 'include',
  })
  return parseResponse<{ case_id: string }>(response)
}

export async function getCase(caseId: string) {
  const response = await fetch(`${API_BASE_URL}/case/${caseId}`, {
    headers: authHeaders(caseId),
    credentials: 'include',
  })
  const raw = await parseResponse<Record<string, unknown>>(response)
  return mapBackendCase(raw)
}

export async function getAudit(caseId: string) {
  const response = await fetch(`${API_BASE_URL}/case/${caseId}/audit`, {
    headers: authHeaders(caseId),
    credentials: 'include',
  })
  const raw = await parseResponse<unknown>(response)
  return mapAudit(caseId, raw)
}

export async function triggerDemoEvent(caseId: string, event: DemoEvent) {
  const response = await fetch(`${API_BASE_URL}/case/${caseId}/step`, {
    method: 'POST',
    headers: {
      ...authHeaders(caseId),
      'Content-Type': 'application/json',
    },
    credentials: 'include',
    body: JSON.stringify({ event }),
  })
  const raw = await parseResponse<Record<string, unknown>>(response)
  const progress =
    ((raw.roadmap as Record<string, unknown>)?.progress_pct as number) ?? 0
  return {
    message: `Step applied (${event}). Roadmap now ${progress}% complete.`,
    case: mapBackendCase(raw),
  }
}
