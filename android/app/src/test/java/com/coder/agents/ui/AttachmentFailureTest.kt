package com.coder.agents.ui

import com.coder.agents.R
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AttachmentFailureTest {
    @Test fun `expired files label by media and never offer a retry`() {
        assertEquals(R.string.attach_expired_image, AttachmentFailure(true, expired = true).label)
        assertEquals(R.string.attach_expired, AttachmentFailure(false, expired = true).label)
        assertFalse(AttachmentFailure(true, expired = true).retryable)
        assertFalse(AttachmentFailure(false, expired = true).retryable)
    }

    @Test fun `ordinary load errors keep failed labels and stay retryable`() {
        assertEquals(R.string.attach_image_failed, AttachmentFailure(true, expired = false).label)
        assertEquals(R.string.attach_load_failed, AttachmentFailure(false, expired = false).label)
        assertTrue(AttachmentFailure(true, expired = false).retryable)
        assertTrue(AttachmentFailure(false, expired = false).retryable)
    }

    @Test fun `only http 404 expires and other statuses stay retryable failures`() {
        assertEquals(AttachmentFailure(true, expired = true), AttachmentFailure.fromStatus(true, 404))
        assertEquals(AttachmentFailure(false, expired = true), AttachmentFailure.fromStatus(false, 404))
        assertEquals(AttachmentFailure(true, expired = false), AttachmentFailure.fromStatus(true, 403))
        assertEquals(AttachmentFailure(false, expired = false), AttachmentFailure.fromStatus(false, 503))
        assertTrue(AttachmentFailure.fromStatus(true, 403).retryable)
        assertTrue(AttachmentFailure.fromStatus(false, 503).retryable)
        assertFalse(AttachmentFailure.fromStatus(false, 404).retryable)
    }
}
