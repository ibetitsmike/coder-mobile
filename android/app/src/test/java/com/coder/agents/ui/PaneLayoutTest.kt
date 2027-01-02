package com.coder.agents.ui

import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.coder.agents.news.FakeSharedPreferences
import org.junit.Assert.*
import org.junit.Test

class PaneLayoutTest {
    private fun layout(width: Int, label: Dp = 12.dp, panel: Boolean = false, keyboard: Boolean = false,
        hinge: PaneHinge? = null, chosen: Dp? = null): PaneSplit? {
        val rail = railWidth(width.dp, label)
        return paneSplit(width.dp, width.dp - rail - sideColumnWidth, 736.dp, panel, keyboard, hinge, chosen)
    }

    private fun sizes(width: Int, label: Dp = 12.dp, panel: Boolean = false, chosen: Dp? = null) =
        layout(width, label, panel, chosen = chosen)?.copy(range = null)

    @Test fun `compact windows have one pane and a rail starts at 600`() {
        assertNull(layout(599))
        assertNull(layout(599, panel = true))
        assertEquals(PaneSplit(220.dp, 12.dp), sizes(600))
        assertEquals(PaneSplit(224.dp, 12.dp), sizes(600, panel = true))
    }

    @Test fun `expanded and open foldable sizes use the handoff pane widths`() {
        for (width in listOf(839, 840, 880, 1200)) {
            assertEquals(PaneSplit(336.dp, 12.dp), sizes(width))
            assertEquals(PaneSplit(380.dp, 12.dp), sizes(width, panel = true))
        }
    }

    @Test fun `keyboard checks the actual conversation width on the correct side`() {
        assertNull(layout(839, keyboard = true))
        assertNotNull(layout(840, keyboard = true))
        assertNull(layout(735, panel = true, keyboard = true))
        assertNotNull(layout(736, panel = true, keyboard = true))
        val hinge = PaneHinge(310.dp, 322.dp, false)
        assertNull(layout(839, panel = true, keyboard = true, hinge = hinge))
        assertNotNull(layout(839, keyboard = true, hinge = hinge))
        assertNotNull(layout(840, panel = true, keyboard = true, hinge = hinge))
    }

    @Test fun `reserve the separating fold and equal breathing room on each side`() {
        val book = PaneHinge(350.dp, 358.dp, false)
        assertEquals(PaneSplit(344.dp, 20.dp), layout(880, hinge = book))
        val tabletop = PaneHinge(300.dp, 300.dp, true)
        assertEquals(PaneSplit(294.dp, 12.dp, stacked = true), layout(880, panel = true, hinge = tabletop))
        assertNull(layout(880, hinge = PaneHinge(730.dp, 738.dp, false)))
        assertNull(layout(880, hinge = PaneHinge(740.dp, 750.dp, true)))
    }

    @Test fun `a chosen width stays between the smallest panes`() {
        assertEquals(PaneSplit(500.dp, 12.dp), sizes(1200, chosen = 500.dp))
        assertEquals(PaneSplit(220.dp, 12.dp), sizes(1200, chosen = 100.dp))
        // 1200 less the rail, the column, the gap and the other pane.
        assertEquals(PaneSplit(704.dp, 12.dp), sizes(1200, chosen = 2000.dp))
        assertEquals(PaneSplit(824.dp, 12.dp), sizes(1200, panel = true, chosen = 2000.dp))
        assertEquals(220.dp..704.dp, layout(1200)?.range)
        assertEquals(PaneSplit(220.dp, 12.dp), sizes(600, chosen = 500.dp))
    }

    @Test fun `a fold decides the split whatever was chosen`() {
        val book = PaneHinge(350.dp, 358.dp, false)
        assertEquals(PaneSplit(344.dp, 20.dp), layout(880, hinge = book, chosen = 500.dp))
    }

    @Test fun `each pair of panes keeps its own width`() {
        val widths = PaneWidths()
        widths[false] = 400.dp
        assertEquals(400.dp, widths[false])
        assertNull(widths[true])
        widths[true] = 500.dp
        widths[false] = null
        assertNull(widths[false])
        assertEquals(500.dp, widths[true])
    }

    @Test fun `the rail is open at first and its state belongs to the device`() {
        val prefs = FakeSharedPreferences()
        val widths = PaneWidths(prefs, "first")
        assertTrue(widths.railOpen)
        widths.toggleRail()
        assertFalse(widths.railOpen)
        val other = PaneWidths(prefs, "second")
        assertFalse(other.railOpen)
        other.toggleRail()
        assertTrue(PaneWidths(prefs, "first").railOpen)
    }

    @Test fun `the rail grows with its labels`() {
        for (width in listOf(600, 700, 840, 1200)) assertEquals(88.dp, railWidth(width.dp, 12.dp))
        for (width in listOf(660, 840, 1200)) assertEquals(152.dp, railWidth(width.dp, 24.dp))
        assertEquals(116.dp, railWidth(700.dp, 18.dp))
        for (label in listOf(12.dp, 18.dp, 24.dp, 40.dp)) {
            assertTrue(label * 5.93f + 4.dp <= railWidth(1200.dp, label))
        }
    }

    @Test fun `the rail leaves room for two panes and the column`() {
        assertEquals(92.dp, railWidth(600.dp, 24.dp))
        assertEquals(151.dp, railWidth(659.dp, 24.dp))
        assertEquals(372.dp, railWidth(880.dp, 200.dp))
        for (width in listOf(600, 615, 650, 700, 839, 840, 880, 1200)) {
            for (label in listOf(12.dp, 16.dp, 18.dp, 24.dp, 40.dp, 64.dp, 200.dp)) {
                val rail = railWidth(width.dp, label)
                assertTrue(rail >= 88.dp)
                assertTrue(rail + sideColumnWidth <= width.dp - 452.dp)
                assertNotNull(layout(width, label))
            }
        }
    }

    @Test fun `splits survive the grown rail in medium and expanded widths`() {
        assertEquals(PaneSplit(220.dp, 12.dp), sizes(600, label = 24.dp))
        assertEquals(PaneSplit(220.dp, 12.dp), sizes(660, label = 24.dp))
        assertEquals(PaneSplit(279.dp, 12.dp), sizes(839, label = 24.dp))
        assertEquals(PaneSplit(380.dp, 12.dp), sizes(839, label = 24.dp, panel = true))
        assertNull(layout(600, label = 24.dp, keyboard = true))
        assertNull(layout(696, label = 24.dp, panel = true, keyboard = true))
        assertNotNull(layout(800, label = 24.dp, panel = true, keyboard = true))
    }

    private fun figure(height: Int, places: Int = 4, label: Dp = 16.dp, top: Dp = 28.dp,
        bottom: Dp = 24.dp, buttons: Dp = 0.dp, needsYou: Boolean = false) =
        railFigure(height.dp, top, bottom, buttons, railContent(places, label), needsYou)

    @Test fun `the figure looks over the edge inside the narrowest rail`() {
        for (needsYou in listOf(false, true)) {
            val figure = figure(736, needsYou = needsYou)!!
            // The window cuts the left side, and both eyes stay in view.
            assertEquals(0.dp, figure.bodyStart)
            assertTrue(figure.start < 0.dp)
            assertTrue(figure.bodyWidth > railWidth(600.dp, 12.dp) * 0.6f)
            // No list begins before the end of the rail, so none runs under the body.
            assertTrue(figure.bodyStart + figure.bodyWidth < railWidth(600.dp, 12.dp))
            // The feet stay below the edge.
            assertTrue(figureBody(needsYou).bottom.dp * peekScale > figureFrame.height * peekScale - figure.sink)
        }
    }

    @Test fun `the body is higher while a chat needs the user`() {
        val rest = figure(736)!!
        val risen = figure(736, needsYou = true)!!
        assertEquals(55.9f, rest.bodyHeight.value, 0.1f)
        assertEquals(8f * peekScale, (risen.bodyHeight - rest.bodyHeight).value, 0.01f)
        assertEquals(rest.copy(bodyHeight = risen.bodyHeight), risen)
    }

    @Test fun `the figure gives way to the places in a low window`() {
        // 28 above, 348 for the rail and 67.1 for the risen figure.
        assertNotNull(figure(444))
        assertNull(figure(443))
        assertNull(figure(443, needsYou = true))
        assertNotNull(figure(380, places = 3))
        assertNull(figure(379, places = 3))
    }

    @Test fun `the figure gives way to large labels and to the system's buttons`() {
        assertNotNull(figure(460, label = 20.dp))
        assertNull(figure(459, label = 20.dp))
        assertNotNull(figure(492, bottom = 48.dp, buttons = 48.dp))
        assertNull(figure(491, bottom = 48.dp, buttons = 48.dp))
        // An inset that is higher than the figure ends the rail before the figure does.
        assertNull(figure(455, bottom = 80.dp))
        assertNotNull(figure(456, bottom = 80.dp))
    }
}
