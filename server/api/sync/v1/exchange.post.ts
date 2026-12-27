import { z } from 'zod'
import { youtubeSongSchema } from '../../../utils/youtube-schemas'
import { authenticateBearerToken, exchangeSync, SyncError } from '../../../utils/device-sync'
import { getRequestLocale } from '../../../utils/locale'
import type { SyncOperation } from '../../../../shared/types/sync'

const author = z.string().regex(/^[A-Za-z0-9_-]{1,64}$/)
const stamp = z.object({
  clock: z.record(author, z.number().int().positive().safe()),
  editedAt: z.number().int().nonnegative().max(8640000000000000),
  by: author,
}).refine(value => Object.keys(value.clock).length <= 32 && Object.hasOwn(value.clock, value.by))

const common = {
  stamp: stamp.optional(),
  operationId: z.string().uuid(),
  sequence: z.number().int().positive().safe(),
  baseRevision: z.number().int().nonnegative().safe(),
}

const operation = z.discriminatedUnion('kind', [
  z.object({
    ...common,
    kind: z.literal('favorite'),
    entityId: z.string().regex(/^youtube:[A-Za-z0-9_-]{11}$/),
    payload: z.object({ song: youtubeSongSchema, favorite: z.boolean() }),
  }),
  z.object({
    ...common,
    kind: z.literal('playlist'),
    entityId: z.string().uuid(),
    payload: z.object({
      name: z.string().trim().min(1).max(100),
      trackIds: z.array(z.string().regex(/^youtube:[A-Za-z0-9_-]{11}$/)).max(20000),
      songs: z.array(youtubeSongSchema).max(20000),
    }),
  }),
  z.object({
    ...common,
    kind: z.literal('deletePlaylist'),
    entityId: z.string().uuid(),
    payload: z.object({}),
  }),
])

const timestamp = z.number().int().nonnegative().max(8640000000000000)

const preferencesSchema = z.object({
  syncLibrary: z.boolean(),
  syncTelemetry: z.boolean(),
  telemetryConfirmedAt: timestamp,
  preferencesUpdatedAt: timestamp,
})

const exchangeSchema = z.object({
  deviceId: z.string().uuid(),
  cursor: z.number().int().nonnegative().safe().default(0),
  operations: z.array(operation).max(100).default([]),
  listeningDeviceId: z.string().uuid().optional(),
  preferences: preferencesSchema.optional(),
  telemetryCursor: z.number().int().nonnegative().safe().default(0),
  sessions: z.array(z.unknown()).max(100).optional(),
  savedAlbums: z.array(z.unknown()).max(50).optional(),
  savedAlbumsCursor: z.number().int().nonnegative().safe().optional(),
})

export default defineEventHandler(async event => {
  const token = getHeader(event, 'authorization')?.match(/^Bearer ([A-Za-z0-9_-]{43})$/)?.[1]
  if (!token) throw createError({ statusCode: 401, message: 'Vincula este dispositivo desde Ajustes.' })

  let tokenDeviceId: string
  try {
    tokenDeviceId = authenticateBearerToken(token)
  } catch (error) {
    if (error instanceof SyncError) throw createError({ statusCode: error.statusCode, message: error.message })
    throw error
  }

  const body = await readValidatedBody(event, exchangeSchema.parse)
  if (body.deviceId !== tokenDeviceId) {
    throw createError({ statusCode: 401, message: 'El dispositivo no está vinculado o su acceso fue revocado.' })
  }

  try {
    return exchangeSync(
      body.deviceId,
      token,
      body.cursor,
      body.operations as SyncOperation[],
      {
        listeningDeviceId: body.listeningDeviceId,
        preferences: body.preferences,
        telemetryCursor: body.telemetryCursor,
        sessions: body.sessions,
        savedAlbums: body.savedAlbums,
        savedAlbumsCursor: body.savedAlbumsCursor,
      },
      Date.now(),
      getRequestLocale(event),
    )
  } catch (error) {
    if (error instanceof SyncError) throw createError({ statusCode: error.statusCode, message: error.message })
    throw error
  }
})
