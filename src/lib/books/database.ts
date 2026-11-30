export function bookWriteError(error: { message: string; code?: string }, formattedBook: unknown) {
  return formattedBook && error.code === 'PGRST202'
    ? 'Book tools need the latest database update. Run SQL Part 1 then Part 2. Your unsaved draft is still available.'
    : error.message;
}
