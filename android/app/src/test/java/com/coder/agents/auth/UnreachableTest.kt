package com.coder.agents.auth

import java.io.IOException
import java.io.InterruptedIOException
import java.net.ConnectException
import java.net.NoRouteToHostException
import java.net.ProtocolException
import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import javax.net.ssl.SSLException
import javax.net.ssl.SSLHandshakeException
import kotlinx.coroutines.CancellationException
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class UnreachableTest {
    @Test fun `unreachable hosts sockets and timeouts classify as unreachable`() {
        for (error in listOf(
            UnknownHostException("coder.example.com"),
            SocketException("Connection refused"),
            ConnectException("Connection refused"),
            NoRouteToHostException("Host unreachable"),
            InterruptedIOException("timeout"),
            SocketTimeoutException("Read timed out"),
        )) {
            assertTrue(error.javaClass.simpleName, error.deploymentUnreachable)
        }
    }

    @Test fun `reachable responses and other failures do not classify as unreachable`() {
        for (error in listOf(
            IOException(),
            IOException("Connection refused"),
            HttpFailure(401),
            HttpFailure(503, "Connection refused"),
            ResponseTooLarge(),
            SessionExpired(),
            ProtocolException("unexpected status line"),
            SSLException("general ssl failure"),
            SSLHandshakeException("certificate not trusted"),
            IllegalArgumentException("decode error"),
            CancellationException(),
        )) {
            assertFalse(error.javaClass.simpleName, error.deploymentUnreachable)
        }
    }
}
