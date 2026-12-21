package com.coder.agents.ui

import com.coder.agents.R
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AttachmentProviderTest {
    @Test fun `known provider aliases resolve to catalog labels after trim and lowercase`() {
        assertEquals(R.string.attach_provider_openai, providerLabelResource(" OpenAI "))
        assertEquals(R.string.attach_provider_anthropic, providerLabelResource("ANTHROPIC"))
        assertEquals(R.string.attach_provider_azure, providerLabelResource("Azure"))
        assertEquals(R.string.attach_provider_bedrock, providerLabelResource("Bedrock"))
        assertEquals(R.string.attach_provider_google, providerLabelResource("google"))
        assertEquals(R.string.attach_provider_compatible, providerLabelResource("OpenAI-Compatible"))
        assertEquals(R.string.attach_provider_compatible, providerLabelResource("openai-compat"))
        assertEquals(R.string.attach_provider_compatible, providerLabelResource("openai_compatible"))
        assertEquals(R.string.attach_provider_openrouter, providerLabelResource("OpenRouter"))
        assertEquals(R.string.attach_provider_vercel, providerLabelResource("Vercel"))
    }

    @Test fun `only missing providers use the fallback resource`() {
        assertNull(providerLabelResource("Ollama"))
        assertEquals(R.string.attach_default_provider, providerLabelResource("  "))
        assertEquals(R.string.attach_default_provider, providerLabelResource(null))
    }
}
