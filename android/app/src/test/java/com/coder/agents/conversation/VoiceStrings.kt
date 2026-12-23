package com.coder.agents.conversation

import com.coder.agents.R
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.w3c.dom.Element

/** The app's English strings, read from the resource files. */
internal object VoiceStrings : VoiceText {
    private val strings = mutableMapOf<String, String>()
    private val plurals = mutableMapOf<String, Map<String, String>>()

    init {
        for (name in listOf("voice", "interactive_tools")) {
            val root = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(File("src/main/res/values/$name.xml")).documentElement
            root.elements("string").forEach { strings[it.getAttribute("name")] = it.textContent }
            root.elements("plurals").forEach { group ->
                plurals[group.getAttribute("name")] = group.elements("item").associate { it.getAttribute("quantity") to it.textContent }
            }
        }
    }

    private fun Element.elements(tag: String) = getElementsByTagName(tag).let { found -> List(found.length) { found.item(it) as Element } }

    private fun name(type: Class<*>, id: Int) = type.fields.first { it.getInt(null) == id }.name

    override fun text(id: Int, vararg args: Any) = strings.getValue(name(R.string::class.java, id)).format(*args)

    override fun count(id: Int, count: Int) =
        plurals.getValue(name(R.plurals::class.java, id)).getValue(if (count == 1) "one" else "other").format(count)
}
