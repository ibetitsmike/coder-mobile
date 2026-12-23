package com.coder.agents.assistant

import android.app.KeyguardManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.annotation.RequiresApi
import androidx.appfunctions.AppFunctionAppUnknownException
import androidx.appfunctions.AppFunctionDeclaration
import androidx.appfunctions.AppFunctionInvalidArgumentException
import androidx.appfunctions.AppFunctionPermissionRequiredException
import androidx.appfunctions.AppFunctionService
import androidx.appfunctions.AppFunctionServiceEntryPoint
import com.coder.agents.MainActivity
import com.coder.agents.NamedChat
import com.coder.agents.auth.Account
import com.coder.agents.auth.SavedSessions
import com.coder.agents.auth.SessionExpired
import com.coder.agents.auth.appLockKey
import com.coder.agents.auth.configuredKey
import com.coder.agents.auth.preferences
import java.io.IOException
import kotlin.random.Random
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONException

private const val signedOut = "The user must sign in to a deployment in the Coder Agents app first."

/**
 * What an assistant can do with the app. Only system assistants may call it. It reads counts and
 * titles, and otherwise only returns a screen to open, which the app lock covers as usual.
 */
@RequiresApi(36)
@AppFunctionServiceEntryPoint(serviceName = "AssistantFunctionService", appFunctionXmlFileName = "assistant_functions")
abstract class AssistantFunctions : AppFunctionService() {
    /**
     * Checks the user's Coder agents: how many chats need the user, failed or are still working. Changes nothing.
     *
     * @return The counts, with the chat titles unless the phone or the app is locked.
     */
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    suspend fun checkMyAgents(): AgentsReport = withContext(Dispatchers.Default) {
        val saved = SavedSessions.get(applicationContext)
        val account = account(saved)
        val digest = try {
            loadAgentsDigest(account, get = saved.session(account)::get)
        } catch (_: SessionExpired) {
            throw AppFunctionPermissionRequiredException(signedOut)
        } catch (_: IOException) {
            throw AppFunctionAppUnknownException("The Coder deployment could not be reached.")
        } catch (_: JSONException) {
            throw AppFunctionAppUnknownException("The Coder deployment sent an answer the app cannot read.")
        }
        // The phone can lock while this loads.
        digest.report(hideTitles = applicationContext.hidesTitles(account))
    }

    /**
     * Gives the screen of one of the user's Coder chats. If the name fits no chat or several, the app shows its search instead.
     *
     * @param chatName The title of the chat, or a part of it.
     * @return Opens the chat in the app.
     */
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    suspend fun openChat(chatName: String): PendingIntent {
        val name = chatName.trim().ifEmpty { throw AppFunctionInvalidArgumentException("The chat name is empty.") }
        requireAccount()
        return screen(NamedChat.intent(applicationContext, name))
    }

    /**
     * Prepares a new Coder chat with the user's request as its message. The agent starts only when the user sends the message in the app.
     *
     * @param request What the coding agent should do, in the user's words.
     * @return Opens the new chat with the request filled in.
     */
    @AppFunctionDeclaration(isDescribedByKDoc = true)
    suspend fun askCoder(request: String): PendingIntent {
        val text = request.trim().ifEmpty { throw AppFunctionInvalidArgumentException("The request is empty.") }
        requireAccount()
        return screen(Intent(applicationContext, MainActivity::class.java).setAction(Intent.ACTION_SEND).setType("text/plain")
            .putExtra(Intent.EXTRA_TEXT, text))
    }

    private suspend fun requireAccount() = withContext(Dispatchers.Default) { account(SavedSessions.get(applicationContext)) }

    private suspend fun account(saved: SavedSessions): Account =
        saved.load().active ?: throw AppFunctionPermissionRequiredException(signedOut)

    // Android compares neither the text nor the time, so each screen gets its own code.
    private fun screen(intent: Intent): PendingIntent = PendingIntent.getActivity(applicationContext, Random.nextInt(), intent,
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_ONE_SHOT or PendingIntent.FLAG_CANCEL_CURRENT)
}

private fun Context.hidesTitles(account: Account): Boolean {
    val prefs = preferences(account)
    // Before the first setup the user has not chosen about the app lock yet.
    return !prefs.getBoolean(configuredKey, false) || prefs.getBoolean(appLockKey, false) ||
        getSystemService(KeyguardManager::class.java).isDeviceLocked
}
