import { readLibraryAsync } from '../utils/library'
import { readSavedAlbums } from '../utils/saved-albums'
export default defineEventHandler(async () => ({ ...await readLibraryAsync(), savedAlbums: readSavedAlbums() }))
