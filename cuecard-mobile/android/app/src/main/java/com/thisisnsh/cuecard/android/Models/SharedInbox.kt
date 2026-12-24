package com.thisisnsh.cuecard.android.models

import android.content.Context
import android.net.Uri
import java.io.File
import java.io.InputStream
import java.util.UUID

/**
 * Where text and files shared from other apps wait for the library to take
 * them in. They're copied here first, as the permission to read a shared file
 * ends with the screen it was shared to. Everything here reads or writes
 * files, so it's called off the main thread.
 */
object SharedInbox {
    /** The name words shared on their own are kept under, with no title. */
    private const val TEXT_NAME = "text.shared"

    /** Something shared, in a folder of its own to `remove` once it has been taken in. */
    class Item(val file: File) {
        /** The words themselves, if they were shared with no title. */
        val text: String? get() = if (file.name == TEXT_NAME) file.readText() else null
        val uri: Uri get() = Uri.fromFile(file)
    }

    private fun folder(context: Context) = File(context.filesDir, "shared-inbox")

    fun add(context: Context, text: String, title: String?) {
        val name = title?.let(::cleanName)?.take(80)?.trim().orEmpty()
        add(context, if (name.isEmpty()) TEXT_NAME else "$name.txt", text.byteInputStream())
    }

    /**
     * Keeps a copy of a shared file under `name`. No more of it is read than
     * could be imported: past that it's refused for its size later.
     */
    fun add(context: Context, name: String, stream: InputStream) {
        val id = "%014d-%s".format(java.util.Locale.ROOT, System.currentTimeMillis(), UUID.randomUUID())
        // Under a hidden name until it's all there, so half of one is never found.
        val hidden = File(folder(context), ".$id")
        try {
            check(hidden.mkdirs())
            File(hidden, cleanName(name).ifEmpty { "Script" }).outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                var total = 0L
                while (total <= DocumentText.MAX_FILE_SIZE) {
                    val count = stream.read(buffer)
                    if (count < 0) break
                    output.write(buffer, 0, count)
                    total += count
                }
            }
            check(hidden.renameTo(File(folder(context), id)))
        } catch (e: Exception) {
            hidden.deleteRecursively()
            throw e
        }
    }

    /** The name comes from another app, and mustn't lead out of the inbox. */
    private fun cleanName(name: String): String =
        name.map { if (it in "/\\:" || it.isISOControl()) ' ' else it }.joinToString("").trim().trimStart('.').trim().takeLast(120)

    /** What's been shared, oldest first. */
    fun items(context: Context): List<Item> =
        folder(context).listFiles().orEmpty()
            .filter { it.isDirectory && !it.name.startsWith(".") }
            .sortedBy { it.name }
            .mapNotNull { entry -> entry.listFiles()?.firstOrNull()?.let(::Item) }

    fun remove(item: Item) {
        item.file.parentFile?.deleteRecursively()
    }
}
