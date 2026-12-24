package com.thisisnsh.cuecard.android.models

import org.xml.sax.Attributes
import org.xml.sax.InputSource
import org.xml.sax.SAXException
import org.xml.sax.ext.DefaultHandler2
import java.io.InputStream
import javax.xml.parsers.SAXParserFactory

/**
 * Goes through a Word document's XML for its words, each paragraph on a line
 * of its own, with what's bold and italic.
 */
internal class WordDocument private constructor() : DefaultHandler2() {
    companion object {
        /** Where a .docx, a ZIP of XML, keeps its words. */
        const val PATH = "word/document.xml"

        /** An earlier version of what's written, or a copy of it for older apps. */
        private val leftOut = setOf("del", "moveFrom", "rPrChange", "pPrChange", "Fallback")

        /** Throws when the XML can't be read. */
        fun read(xml: InputStream): List<Pair<String, EmphasisStyle>> {
            val document = WordDocument()
            val reader = SAXParserFactory.newInstance().apply { isNamespaceAware = true }.newSAXParser().xmlReader
            reader.contentHandler = document
            reader.errorHandler = document
            reader.entityResolver = document
            // Word never writes a document type, which could pull in other files.
            reader.setProperty("http://xml.org/sax/properties/lexical-handler", document)
            reader.parse(InputSource(xml))
            return document.pieces.map { (text, style) -> text.toString() to style }
        }
    }

    private val pieces = mutableListOf<Pair<StringBuilder, EmphasisStyle>>()
    private var style = EmphasisStyle.NONE
    private var isInRun = false
    private var isInText = false
    /** How deep it is in something left out. */
    private var skipped = 0

    private fun add(text: String, style: EmphasisStyle = EmphasisStyle.NONE) {
        val last = pieces.lastOrNull()
        if (last != null && last.second == style) last.first.append(text) else pieces += StringBuilder(text) to style
    }

    override fun startDTD(name: String?, publicId: String?, systemId: String?) {
        throw SAXException("A Word document has no document type")
    }

    override fun startElement(uri: String?, localName: String, qName: String?, attributes: Attributes) {
        if (skipped > 0 || localName in leftOut) {
            skipped += 1
            return
        }
        if (uri?.contains("wordprocessingml") != true) return
        when (localName) {
            "r" -> {
                isInRun = true
                style = EmphasisStyle.NONE
            }
            "b" -> if (isInRun && isOn(attributes)) style = style.union(EmphasisStyle.BOLD)
            "i" -> if (isInRun && isOn(attributes)) style = style.union(EmphasisStyle.ITALIC)
            "t" -> isInText = true
            "tab" -> if (isInRun) add(" ", style)
            "br", "cr" -> if (isInRun) add("\n", style)
        }
    }

    override fun endElement(uri: String?, localName: String, qName: String?) {
        if (skipped > 0) {
            skipped -= 1
            return
        }
        if (uri?.contains("wordprocessingml") != true) return
        when (localName) {
            "r" -> isInRun = false
            "t" -> isInText = false
            "p" -> add("\n")
        }
    }

    override fun characters(characters: CharArray, start: Int, length: Int) {
        if (isInText && skipped == 0) add(String(characters, start, length), style)
    }

    /** `<w:b/>` turns it on, and `<w:b w:val="0"/>` off. */
    private fun isOn(attributes: Attributes): Boolean {
        val value = (0 until attributes.length).firstOrNull { attributes.getLocalName(it) == "val" }?.let(attributes::getValue)
        return value !in setOf("0", "false", "off")
    }
}
