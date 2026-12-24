package com.thisisnsh.cuecard.android.models

import android.content.Context
import android.net.Uri
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.io.MemoryUsageSetting
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.encryption.InvalidPasswordException
import com.tom_roush.pdfbox.text.PDFTextStripper
import com.tom_roush.pdfbox.text.TextPosition
import java.io.File
import java.io.FilterInputStream
import java.io.InputStream
import java.util.zip.ZipInputStream

/**
 * The words in a PDF or a Word document, as a script. Everything here reads
 * files, so it's called off the main thread.
 */
object DocumentText {
    enum class Kind { PDF, WORD }

    /** The largest document imported, in bytes. Its pictures count, though they aren't kept. */
    const val MAX_FILE_SIZE = 100L * 1024 * 1024

    const val PDF_TYPE = "application/pdf"
    /** A Word document, as Word has saved them since 2007. The older .doc can't be read. */
    const val WORD_TYPE = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"

    /** The types the document picker offers for these. */
    val importableMimeTypes = arrayOf(PDF_TYPE, WORD_TYPE)

    /** The document has no words in it, as a scan doesn't. */
    class NoText : Exception()
    /** It can't be read without its password. */
    class Locked : Exception()
    class Unreadable : Exception()

    /** Which document a picked file is, or null for anything else. One that lost its name is known by how it starts. */
    fun kind(context: Context, uri: Uri): Kind? {
        val name = ScriptFile.displayName(context, uri).lowercase()
        if (name.endsWith(".pdf")) return Kind.PDF
        if (name.endsWith(".docx")) return Kind.WORD
        when (runCatching { context.contentResolver.getType(uri) }.getOrNull()) {
            PDF_TYPE -> return Kind.PDF
            WORD_TYPE -> return Kind.WORD
        }
        val start = runCatching { context.contentResolver.openInputStream(uri)?.use { start(it, 5) } }.getOrNull() ?: return null
        return if (String(start, Charsets.ISO_8859_1) == "%PDF-") Kind.PDF else null
    }

    /** Throws `NoText`, `Locked`, `ScriptFile.FileTooLarge`, or something else if it can't be read. */
    fun read(context: Context, uri: Uri, kind: Kind): String {
        val copy = File.createTempFile("import", null, context.cacheDir)
        try {
            // A PDF is read from its end, which a picked file can't be.
            context.contentResolver.openInputStream(uri)?.use { input ->
                copy.outputStream().use { limited(input).copyTo(it) }
            } ?: throw Unreadable()
            val text = if (kind == Kind.PDF) pdf(context, copy) else word(copy)
            if (text.isBlank()) throw NoText()
            return text
        } catch (e: StackOverflowError) {
            throw Unreadable()
        } catch (e: OutOfMemoryError) {
            throw Unreadable()
        } finally {
            copy.delete()
        }
    }

    private fun start(stream: InputStream, count: Int): ByteArray {
        val bytes = ByteArray(count)
        var read = 0
        while (read < count) {
            val more = stream.read(bytes, read, count - read)
            if (more < 0) break
            read += more
        }
        return bytes.copyOf(read)
    }

    /** The stream, held to `MAX_FILE_SIZE`: not every file says how big it is, and a ZIP can hold far more than its size. */
    private fun limited(stream: InputStream): InputStream = object : FilterInputStream(stream) {
        private var total = 0L

        private fun count(read: Int) {
            if (read > 0) total += read
            if (total > MAX_FILE_SIZE) throw ScriptFile.FileTooLarge(total)
        }

        override fun read(): Int = super.read().also { if (it >= 0) count(1) }

        override fun read(bytes: ByteArray, offset: Int, length: Int): Int = super.read(bytes, offset, length).also(::count)
    }

    // MARK: - PDF

    private fun pdf(context: Context, file: File): String {
        PDFBoxResourceLoader.init(context.applicationContext)
        val memory = MemoryUsageSetting.setupTempFileOnly().setTempDir(context.cacheDir)
        val document = try {
            PDDocument.load(file, memory)
        } catch (e: InvalidPasswordException) {
            throw Locked()
        }
        return document.use { DocumentParagraphs.text(LineReader().pages(it)) }
    }

    /** Takes down each line of a PDF with where it's set on the page. */
    private class LineReader : PDFTextStripper() {
        private val pages = mutableListOf<MutableList<DocumentParagraphs.Line>>()
        private val text = StringBuilder()
        private val positions = mutableListOf<TextPosition>()

        fun pages(document: PDDocument): List<List<DocumentParagraphs.Line>> {
            getText(document)
            return pages
        }

        override fun writePageStart() {
            pages += mutableListOf<DocumentParagraphs.Line>()
        }

        override fun writeString(text: String, textPositions: List<TextPosition>) {
            this.text.append(text)
            positions += textPositions
        }

        override fun writeWordSeparator() {
            text.append(' ')
        }

        override fun writeLineSeparator() = finishLine()
        override fun writeParagraphStart() = finishLine()
        override fun writeParagraphEnd() = finishLine()
        override fun endArticle() = finishLine()
        override fun writePageEnd() = finishLine()

        private fun finishLine() {
            val line = text.toString().trim()
            val set = positions.filter { !it.unicode.isNullOrBlank() }
            if (line.isNotEmpty() && set.isNotEmpty()) {
                val start = set.minOf { it.xDirAdj }.toDouble()
                val end = set.maxOf { it.xDirAdj + it.widthDirAdj }.toDouble()
                pages.lastOrNull()?.add(DocumentParagraphs.Line(line, start, end - start, -set.maxOf { it.yDirAdj }.toDouble()))
            }
            text.clear()
            positions.clear()
        }
    }

    // MARK: - Word

    private fun word(file: File): String {
        val start = file.inputStream().use { start(it, 4) }
        // One with a password isn't a ZIP at all, but an older kind of file.
        if (start.contentEquals(byteArrayOf(0xD0.toByte(), 0xCF.toByte(), 0x11, 0xE0.toByte()))) throw Locked()
        ZipInputStream(file.inputStream().buffered()).use { zip ->
            while (true) {
                val entry = zip.nextEntry ?: throw Unreadable()
                if (entry.name == WordDocument.PATH) return ScriptFile.markdown(WordDocument.read(limited(zip)))
            }
        }
    }
}
