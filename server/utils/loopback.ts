import { createError, getHeader, type H3Event } from 'h3'
import { tServer } from './locale'

export function requireLoopback(event: H3Event): void {
  const requestHost = getHeader(event, 'host') || ''
  const hostname = requestHost.replace(/:\d+$/, '').toLowerCase()
  if (!['localhost', '127.0.0.1', '[::1]'].includes(hostname)) {
    throw createError({ statusCode: 403, message: tServer(event, 'errors.syncLoopbackOnly') })
  }
}
