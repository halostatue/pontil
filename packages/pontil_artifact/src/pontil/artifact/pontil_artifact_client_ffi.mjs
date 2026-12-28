export function configureRequest(request, redirect) {
  return new globalThis.Request(request, { redirect });
}
