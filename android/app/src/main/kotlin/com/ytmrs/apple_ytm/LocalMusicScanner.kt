package com.ytmrs.apple_ytm

import android.content.Context
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import java.io.File
import java.security.MessageDigest

/**
 * "Música local": lists the audio files under the folders the user picked.
 *
 * Metadata comes from MediaStore (instant, already indexed by Android); files
 * Android hasn't indexed yet are read with MediaMetadataRetriever and handed
 * to the media scanner so the next scan is fast. One cover per album is
 * extracted to [artDir] (embedded picture, else cover.jpg / folder.jpg).
 */
object LocalMusicScanner {
    private val audioExt = setOf(
        "mp3", "m4a", "aac", "flac", "ogg", "oga", "opus", "wav", "wma", "amr", "3gp", "mka", "webm"
    )
    private val folderCovers = listOf("cover.jpg", "folder.jpg", "cover.png", "folder.png", "front.jpg", "album.jpg")

    /** content://…tree/primary:Music/Rock → /storage/emulated/0/Music/Rock */
    fun treeUriToPath(uri: Uri): String? {
        val docId = try {
            DocumentsContract.getTreeDocumentId(uri)
        } catch (_: Exception) {
            return null
        }
        val parts = docId.split(":", limit = 2)
        val volume = parts[0]
        val rel = if (parts.size > 1) parts[1] else ""
        val base = if (volume.equals("primary", ignoreCase = true)) {
            @Suppress("DEPRECATION")
            Environment.getExternalStorageDirectory().absolutePath
        } else {
            "/storage/$volume"
        }
        return if (rel.isEmpty()) base else "$base/$rel"
    }

    private data class Meta(
        val title: String?,
        val artist: String?,
        val album: String?,
        val durationMs: Long,
        val track: Int
    )

    fun scan(context: Context, folders: List<String>, artDir: File): List<Map<String, Any?>> {
        artDir.mkdirs()
        val roots = folders.map { File(it) }.filter { it.isDirectory }
        if (roots.isEmpty()) return emptyList()

        // 1. Files on disk.
        val files = ArrayList<File>()
        val seen = HashSet<String>()
        for (root in roots) walk(root, files, seen, 0)

        // 2. MediaStore metadata for those folders.
        val indexed = queryMediaStore(context, roots.map { it.absolutePath })

        val unindexed = ArrayList<String>()
        val retriever = MediaMetadataRetriever()
        val albumArt = HashMap<String, String?>()
        val out = ArrayList<Map<String, Any?>>(files.size)
        try {
            for (f in files) {
                val path = f.absolutePath
                var meta = indexed[path]
                if (meta == null) {
                    unindexed.add(path)
                    meta = readTags(retriever, path)
                }
                val title = meta.title?.takeIf { it.isNotBlank() && it != "<unknown>" }
                    ?: f.nameWithoutExtension
                val artist = meta.artist?.takeIf { it.isNotBlank() && it != "<unknown>" }
                val album = meta.album?.takeIf { it.isNotBlank() && it != "<unknown>" }
                    ?: f.parentFile?.name

                val albumKey = "${album ?: ""}|${artist ?: ""}|${f.parent ?: ""}".lowercase()
                val art = albumArt.getOrPut(albumKey) { coverFor(retriever, f, albumKey, artDir) }

                out.add(
                    mapOf(
                        "path" to path,
                        "title" to title,
                        "artist" to artist,
                        "album" to album,
                        "durationMs" to meta.durationMs,
                        "track" to meta.track,
                        "size" to f.length(),
                        "modified" to f.lastModified(),
                        "art" to art
                    )
                )
            }
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {
            }
        }

        if (unindexed.isNotEmpty()) {
            try {
                MediaScannerConnection.scanFile(context, unindexed.toTypedArray(), null, null)
            } catch (_: Exception) {
            }
        }
        return out
    }

    private fun walk(dir: File, out: MutableList<File>, seen: MutableSet<String>, depth: Int) {
        if (depth > 12) return
        val canonical = try {
            dir.canonicalPath
        } catch (_: Exception) {
            dir.absolutePath
        }
        if (!seen.add(canonical)) return
        val children = dir.listFiles() ?: return
        for (c in children) {
            if (c.name.startsWith(".")) continue
            if (c.isDirectory) {
                // Apolo's own downloads already live in the library, and
                // Android/ holds other apps' private data (and is huge).
                if (c.name == "Apolo" && c.parentFile?.name == "Music") continue
                if (depth == 0 && c.name == "Android") continue
                walk(c, out, seen, depth + 1)
            } else if (c.extension.lowercase() in audioExt && c.length() > 32 * 1024) {
                out.add(c)
            }
        }
    }

    private fun queryMediaStore(context: Context, roots: List<String>): Map<String, Meta> {
        val result = HashMap<String, Meta>()
        @Suppress("DEPRECATION")
        val dataCol = MediaStore.Audio.Media.DATA
        val projection = arrayOf(
            dataCol,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.TRACK
        )
        val selection = roots.joinToString(" OR ") { "$dataCol LIKE ?" }
        val args = roots.map { "${it.trimEnd('/')}/%" }.toTypedArray()
        try {
            context.contentResolver.query(
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                projection,
                selection,
                args,
                null
            )?.use { c ->
                while (c.moveToNext()) {
                    val path = c.getString(0) ?: continue
                    result[path] = Meta(
                        title = c.getString(1),
                        artist = c.getString(2),
                        album = c.getString(3),
                        durationMs = c.getLong(4),
                        track = c.getInt(5) % 1000
                    )
                }
            }
        } catch (_: Exception) {
            // No MediaStore access: every file falls back to reading its tags.
        }
        return result
    }

    private fun readTags(r: MediaMetadataRetriever, path: String): Meta = try {
        r.setDataSource(path)
        Meta(
            title = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE),
            artist = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST)
                ?: r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUMARTIST),
            album = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUM),
            durationMs = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L,
            track = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_CD_TRACK_NUMBER)
                ?.substringBefore('/')?.trim()?.toIntOrNull() ?: 0
        )
    } catch (_: Exception) {
        Meta(null, null, null, 0L, 0)
    }

    private fun coverFor(r: MediaMetadataRetriever, file: File, albumKey: String, artDir: File): String? {
        val out = File(artDir, "${sha1(albumKey)}.jpg")
        if (out.exists() && out.length() > 0) return out.absolutePath
        try {
            r.setDataSource(file.absolutePath)
            val pic = r.embeddedPicture
            if (pic != null && pic.isNotEmpty()) {
                out.writeBytes(pic)
                return out.absolutePath
            }
        } catch (_: Exception) {
        }
        val dir = file.parentFile ?: return null
        for (name in folderCovers) {
            val f = File(dir, name)
            if (f.isFile) {
                return try {
                    f.copyTo(out, overwrite = true).absolutePath
                } catch (_: Exception) {
                    f.absolutePath
                }
            }
        }
        return null
    }

    private fun sha1(s: String): String {
        val d = MessageDigest.getInstance("SHA-1").digest(s.toByteArray())
        return d.joinToString("") { "%02x".format(it) }.take(20)
    }
}
