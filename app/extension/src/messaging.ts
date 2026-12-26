/** The background's answer to a message from the popup or the content script. */
export type Reply<T> =
  | { ok: true; data: T }
  | { ok: false; error: { code: string; message: string; details?: Record<string, unknown> } };

/** Sends a message to the background. A missing or failed answer becomes E_INTERNAL. */
export async function call<T>(message: unknown): Promise<Reply<T>> {
  try {
    const r = (await chrome.runtime.sendMessage(message)) as Reply<T> | undefined;
    return r ?? { ok: false, error: { code: 'E_INTERNAL', message: '' } };
  } catch {
    return { ok: false, error: { code: 'E_INTERNAL', message: '' } };
  }
}
