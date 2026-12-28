package com.coder.agents.news

import androidx.core.content.edit
import java.io.File
import java.time.LocalDate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WhatsNewTest {
    private fun entry(number: Int, date: String = "2026-12-27") =
        NewsEntry(number, LocalDate.parse(date), "Text $number", null)

    private fun model(prefs: FakeSharedPreferences, entries: List<NewsEntry>, installed: Long = 100, updated: Long = 200) =
        WhatsNew(prefs, { entries }, installed, updated)

    @Test fun `the real asset is ordered and bounded`() {
        val file = listOf(
            File("src/main/assets/whats-new.json"),
            File("app/src/main/assets/whats-new.json"),
            File("android/app/src/main/assets/whats-new.json"),
        ).first { it.isFile }
        val entries = decodeNews(file.readText())
        assertEquals(6, entries.size)
        assertTrue(entries.zipWithNext().all { (newer, older) -> newer.number > older.number })
        assertTrue(entries.zipWithNext().all { (newer, older) -> !older.date.isAfter(newer.date) })
        entries.forEach { entry ->
            assertTrue(entry.text.isNotBlank())
            assertTrue(entry.text.length <= 160)
            assertFalse(entry.text.contains('\u2013') || entry.text.contains('\u2014'))
            entry.tip?.let { tip ->
                assertTrue(tip.length <= 120)
                assertFalse(tip.contains('\u2013') || tip.contains('\u2014'))
            }
        }
    }

    @Test fun `decoder reads the optional try field`() {
        val entries = decodeNews("""[{"number":2,"date":"2026-12-27","text":"Two","try":"Try two"},{"number":1,"date":"2026-12-26","text":"One","tip":"Try one"}]""")
        assertEquals(listOf("Try two", "Try one"), entries.map { it.tip })
        assertNull(decodeNews("""[{"number":1,"date":"2026-12-26","text":"One"}]""")[0].tip)
    }

    @Test fun `a stored number shows only higher entries`() {
        val prefs = FakeSharedPreferences()
        prefs.edit { putInt("seen", 2) }
        val news = model(prefs, listOf(entry(4), entry(3), entry(2), entry(1)))
        news.start(true)
        assertEquals(listOf(4, 3), news.unseen.map { it.number })
    }

    @Test fun `everything is seen when the stored number is highest`() {
        val prefs = FakeSharedPreferences()
        prefs.edit { putInt("seen", 4) }
        val news = model(prefs, listOf(entry(4), entry(3)))
        news.start(true)
        assertTrue(news.unseen.isEmpty())
    }

    @Test fun `an update with an account shows everything without a stored number`() {
        val prefs = FakeSharedPreferences()
        val news = model(prefs, listOf(entry(2), entry(1)))
        news.start(true)
        assertEquals(listOf(2, 1), news.unseen.map { it.number })
        assertFalse(prefs.contains("seen"))
    }

    @Test fun `no number without an account stores the highest`() {
        val prefs = FakeSharedPreferences()
        val news = model(prefs, listOf(entry(2), entry(1)))
        news.start(false)
        assertTrue(news.unseen.isEmpty())
        assertEquals(2, prefs.getInt("seen", 0))
    }

    @Test fun `no number with an account and equal times stores the highest`() {
        val prefs = FakeSharedPreferences()
        val news = model(prefs, listOf(entry(2), entry(1)), installed = 100, updated = 100)
        news.start(true)
        assertTrue(news.unseen.isEmpty())
        assertEquals(2, prefs.getInt("seen", 0))
    }

    @Test fun `a second start changes nothing`() {
        val prefs = FakeSharedPreferences()
        val news = model(prefs, listOf(entry(2), entry(1)))
        news.start(false)
        news.start(true)
        assertTrue(news.unseen.isEmpty())
        assertEquals(2, prefs.getInt("seen", 0))
    }

    @Test fun `close stores the highest and empties unseen`() {
        val prefs = FakeSharedPreferences()
        val news = model(prefs, listOf(entry(2), entry(1)))
        news.start(true)
        news.close()
        assertTrue(news.unseen.isEmpty())
        assertEquals(2, prefs.getInt("seen", 0))
    }

    @Test fun `an unsorted list uses its highest number`() {
        val prefs = FakeSharedPreferences()
        val news = model(prefs, listOf(entry(2), entry(5), entry(3)))
        news.start(false)
        assertEquals(5, prefs.getInt("seen", 0))
        val otherPrefs = FakeSharedPreferences()
        val other = model(otherPrefs, listOf(entry(2), entry(5), entry(3)))
        other.start(true)
        assertEquals(listOf(2, 5, 3), other.unseen.map { it.number })
        other.close()
        assertEquals(5, otherPrefs.getInt("seen", 0))
    }
}
