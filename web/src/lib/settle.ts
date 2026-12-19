/** A data-layer promise → { data, error } (for screens written around that shape). Never rejects. */
export async function settle<T>(promise: Promise<T>): Promise<{ data: T; error: null } | { data: null; error: unknown }> {
  try {
    return { data: await promise, error: null }
  } catch (error) {
    return { data: null, error }
  }
}
