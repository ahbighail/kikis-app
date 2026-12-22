import type { ChannelSession } from './ChannelSession'

export const LAST_REGISTERED_AT_KEY = 'lastRegisteredAt'

export interface SessionWriteStorage {
  put(key: string, value: number): Promise<void>
  get(key: string): Promise<number | undefined>
}

export interface SessionWriteContext {
  storage: SessionWriteStorage
}

export interface SessionWriteDeps {
  upsertRegistration: (session: ChannelSession) => Promise<void>
  now?: () => number
}

/**
 * Persists the registration timestamp only after the registry upsert succeeds.
 * A failed upsert leaves the registration window open so the next call can
 * retry immediately; once a write succeeds, later calls respect the stored
 * timestamp.
 */
export async function writeRegistrationTimestamp(
  ctx: SessionWriteContext,
  session: ChannelSession,
  deps: SessionWriteDeps,
): Promise<number> {
  await deps.upsertRegistration(session)
  const timestamp = (deps.now ?? Date.now)()
  await ctx.storage.put(LAST_REGISTERED_AT_KEY, timestamp)
  return timestamp
}
