package com.thisisnsh.cuecard.android.models

import com.thisisnsh.cuecard.android.models.DocumentParagraphs.Line
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class ImportedDocumentTest {
    private fun word(body: String, start: String = ""): String {
        val xml = """<?xml version="1.0" encoding="UTF-8"?>$start<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>$body</w:body></w:document>"""
        return ScriptFile.markdown(WordDocument.read(xml.byteInputStream()))
    }

    @Test
    fun wordKeepsBoldAndItalicAndLeavesOutDeletedText() {
        val text = word(
            """<w:p><w:r><w:t>Hello </w:t></w:r><w:r><w:rPr><w:b/></w:rPr><w:t>world</w:t></w:r>""" +
                """<w:del><w:r><w:t>gone</w:t></w:r></w:del></w:p>""" +
                """<w:p><w:r><w:rPr><w:b w:val="0"/><w:i/></w:rPr><w:t>again</w:t><w:br/><w:t>here</w:t></w:r></w:p>"""
        )
        assertEquals("Hello *world*\n_again_\n_here_\n", text)
    }

    @Test
    fun wordWithADocumentTypeIsRefused() {
        assertThrows(Exception::class.java) { word("<w:p/>", """<!DOCTYPE a [<!ENTITY b "c">]>""") }
    }

    private fun lines(vararg lines: Triple<String, Double, Double>): List<Line> =
        lines.map { (text, x, y) -> Line(text, x, text.length * 5.0, y) }

    @Test
    fun linesOfAParagraphAreJoined() {
        val page = lines(
            Triple("The first line runs all the way to the edge", 50.0, 700.0),
            Triple("and carries on here with a word that is com-", 50.0, 686.0),
            Triple("plete, then a well-known word, then well-", 50.0, 672.0),
            Triple("known again, and it ends on this one here.", 50.0, 658.0),
            Triple("A second paragraph after a wider space goes", 50.0, 630.0),
            Triple("on.", 50.0, 616.0),
            Triple("7", 300.0, 40.0)
        )
        assertEquals(
            "The first line runs all the way to the edge and carries on here with a word that is complete, " +
                "then a well-known word, then well-known again, and it ends on this one here.\n\n" +
                "A second paragraph after a wider space goes on.",
            DocumentParagraphs.text(listOf(page))
        )
    }

    @Test
    fun aLoneHyphenAtTheEndOfALineStays() {
        val page = lines(
            Triple("things we learned this year, and what a well-", 50.0, 700.0),
            Triple("known problem taught us about patience, truly.", 50.0, 686.0)
        )
        assertEquals(
            "things we learned this year, and what a well-known problem taught us about patience, truly.",
            DocumentParagraphs.text(listOf(page))
        )
    }

    @Test
    fun listItemsStartParagraphs() {
        val page = lines(Triple("• One thing", 50.0, 700.0), Triple("• Another", 50.0, 686.0), Triple("1. Third", 50.0, 672.0))
        assertEquals("• One thing\n\n• Another\n\n1. Third", DocumentParagraphs.text(listOf(page)))
    }
}
