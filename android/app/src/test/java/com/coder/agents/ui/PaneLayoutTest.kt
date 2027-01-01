package com.coder.agents.ui

import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import org.junit.Assert.*
import org.junit.Test

class PaneLayoutTest {
    private fun layout(width: Int, label: Dp = 12.dp, panel: Boolean = false, keyboard: Boolean = false,
        hinge: PaneHinge? = null, chosen: Dp? = null): PaneSplit? {
        val rail = railLayout(width.dp, label)
        return paneSplit(width.dp, width.dp - rail.width - rail.endInset, 736.dp, panel, keyboard, hinge, chosen)
    }

    private fun sizes(width: Int, label: Dp = 12.dp, panel: Boolean = false, chosen: Dp? = null) =
        layout(width, label, panel, chosen = chosen)?.copy(range = null)

    @Test fun `compact windows have one pane and a rail starts at 600`() {
        assertNull(layout(599))
        assertNull(layout(599, panel = true))
        assertEquals(PaneSplit(220.dp, 12.dp), sizes(600))
        assertEquals(PaneSplit(264.dp, 12.dp), sizes(600, panel = true))
    }

    @Test fun `expanded and open foldable sizes use the handoff pane widths`() {
        for (width in listOf(839, 840, 880, 1200)) {
            assertEquals(PaneSplit(336.dp, 12.dp), sizes(width))
            assertEquals(PaneSplit(380.dp, 12.dp), sizes(width, panel = true))
        }
    }

    @Test fun `keyboard checks the actual conversation width on the correct side`() {
        assertNull(layout(811, keyboard = true))
        assertNotNull(layout(812, keyboard = true))
        assertNull(layout(695, panel = true, keyboard = true))
        assertNotNull(layout(696, panel = true, keyboard = true))
        val hinge = PaneHinge(320.dp, 332.dp, false)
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
        // 1200 less the rail, its inset, the gap and the other pane.
        assertEquals(PaneSplit(744.dp, 12.dp), sizes(1200, chosen = 2000.dp))
        assertEquals(PaneSplit(864.dp, 12.dp), sizes(1200, panel = true, chosen = 2000.dp))
        assertEquals(220.dp..744.dp, layout(1200)?.range)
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

    @Test fun `rail keeps its base size and inset at normal label sizes`() {
        assertEquals(RailMetrics(88.dp, 16.dp), railLayout(600.dp, 12.dp))
        assertEquals(RailMetrics(88.dp, 16.dp), railLayout(1200.dp, 12.dp))
    }

    @Test fun `rail grows with the resolved label size across widths`() {
        for (width in listOf(839, 840, 880, 1200)) {
            assertEquals(RailMetrics(152.dp, 16.dp), railLayout(width.dp, 24.dp))
        }
        assertEquals(RailMetrics(116.dp, 16.dp), railLayout(700.dp, 18.dp))
    }

    @Test fun `the rail has room for its widest name`() {
        for (label in listOf(12.dp, 18.dp, 24.dp, 40.dp)) {
            assertTrue(label * 5.93f + 4.dp <= railLayout(1200.dp, label).width)
        }
    }

    @Test fun `tight medium shrinks the end margin then the rail to keep two panes`() {
        assertEquals(RailMetrics(152.dp, 11.dp), railLayout(615.dp, 24.dp))
        assertEquals(RailMetrics(152.dp, 8.dp), railLayout(612.dp, 24.dp))
        assertEquals(RailMetrics(152.dp, 4.dp), railLayout(608.dp, 24.dp))
        assertEquals(RailMetrics(151.dp, 4.dp), railLayout(607.dp, 24.dp))
        assertEquals(RailMetrics(144.dp, 4.dp), railLayout(600.dp, 24.dp))
        assertEquals(RailMetrics(144.dp, 4.dp), railLayout(600.dp, 40.dp))
        assertEquals(RailMetrics(248.dp, 16.dp), railLayout(880.dp, 40.dp))
    }

    @Test fun `rail and inset stay inside very large bounds and always fit two panes`() {
        assertEquals(RailMetrics(392.dp, 16.dp), railLayout(880.dp, 64.dp))
        assertEquals(RailMetrics(424.dp, 4.dp), railLayout(880.dp, 200.dp))
        for (width in listOf(600, 615, 650, 700, 839, 840, 880, 1200)) {
            for (label in listOf(12.dp, 16.dp, 18.dp, 24.dp, 40.dp, 64.dp, 200.dp)) {
                val rail = railLayout(width.dp, label)
                assertTrue(rail.width >= 88.dp)
                assertTrue(rail.endInset in 4.dp..16.dp)
                assertTrue(rail.width + rail.endInset <= width.dp - 452.dp)
            }
        }
    }

    @Test fun `splits survive the grown rail in medium and expanded widths`() {
        assertEquals(PaneSplit(220.dp, 12.dp), sizes(600, label = 24.dp))
        assertEquals(PaneSplit(220.dp, 12.dp), sizes(660, label = 24.dp))
        assertEquals(PaneSplit(319.dp, 12.dp), sizes(839, label = 24.dp))
        assertEquals(PaneSplit(380.dp, 12.dp), sizes(839, label = 24.dp, panel = true))
        assertNull(layout(600, label = 24.dp, keyboard = true))
        assertNull(layout(696, label = 24.dp, panel = true, keyboard = true))
        assertNotNull(layout(760, label = 24.dp, panel = true, keyboard = true))
    }

    private fun figure(height: Int, places: Int = 4, label: Dp = 16.dp, search: Boolean = true, top: Dp = 28.dp,
        bottom: Dp = 24.dp, buttons: Dp = 0.dp, needsYou: Boolean = false) =
        railFigure(height.dp, top, bottom, buttons, railContent(places, label, search), needsYou)

    @Test fun `the figure looks over the edge inside the narrowest rail`() {
        for (needsYou in listOf(false, true)) {
            val figure = figure(736, needsYou = needsYou)!!
            assertEquals(2.dp, figure.start)
            assertEquals(26.dp, figure.sink)
            assertTrue(figure.bodyStart > 0.dp)
            // No list begins before the end of the rail, so none runs under the body.
            assertTrue(figure.bodyStart + figure.bodyWidth < railLayout(600.dp, 12.dp).width)
            // The feet stay below the edge.
            assertTrue(figureBody(needsYou).bottom.dp * peekScale > figureFrame.height * peekScale - figure.sink)
        }
    }

    @Test fun `the body is higher while a chat needs the user`() {
        val rest = figure(736)!!
        val risen = figure(736, needsYou = true)!!
        assertEquals(31.7f, rest.bodyHeight.value, 0.1f)
        assertEquals(8f * peekScale, (risen.bodyHeight - rest.bodyHeight).value, 0.01f)
        assertEquals(rest.copy(bodyHeight = risen.bodyHeight), risen)
    }

    @Test fun `the figure gives way to the places in a low window`() {
        // 28 above, 452 for the rail and 40.1 for the risen figure.
        assertNotNull(figure(521))
        assertNull(figure(520))
        assertNull(figure(520, needsYou = true))
        assertNull(figure(360, places = 3, search = false))
        assertNotNull(figure(520, places = 3))
        assertNotNull(figure(520, search = false))
    }

    @Test fun `the figure gives way to large labels and to the system's buttons`() {
        assertNotNull(figure(537, label = 20.dp))
        assertNull(figure(536, label = 20.dp))
        assertNotNull(figure(569, bottom = 48.dp, buttons = 48.dp))
        assertNull(figure(568, bottom = 48.dp, buttons = 48.dp))
        // An inset that is higher than the figure ends the rail before the figure does.
        assertNull(figure(539, bottom = 60.dp))
        assertNotNull(figure(540, bottom = 60.dp))
    }
}
