export function clearCartState<T>(current: T[]): T[] {
  return current.length === 0 ? current : [];
}
