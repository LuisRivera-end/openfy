type PublicEnvironment = Record<string, string | undefined>
export function publicSettings(env: PublicEnvironment): { origin: string, project: string, database: string }
export function render(source: string, env: PublicEnvironment): string
export function verifyPublicService(origin: string, request?: (url: string, init: RequestInit) => Promise<Response>): Promise<void>
