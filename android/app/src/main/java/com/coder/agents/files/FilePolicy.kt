package com.coder.agents.files

import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import com.coder.agents.workspaces.BuildRequests
import com.coder.agents.workspaces.Workspace
import com.coder.agents.workspaces.WorkspaceAgent
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import org.json.JSONObject

internal enum class TransferBlock { Agent, Deployment, Template }

internal suspend fun transferBlock(session: Session, workspace: Workspace, host: FileHost): TransferBlock? =
    coroutineScope {
        val requests = BuildRequests(session.account.origin)
        val deployment = async {
            JSONObject(session.get(requests.entitlements)).optJSONObject("features")
                ?.optJSONObject("browser_only")?.optBoolean("enabled") == true
        }
        val template = async {
            try {
                JSONObject(session.get(requests.template(workspace))).optBoolean("browser_only") == true
            } catch (e: HttpFailure) {
                if (e.status == 403 || e.status == 404) false else throw e
            }
        }
        val deploymentBlocked = deployment.await()
        val templateBlocked = template.await()
        when {
            host.blocked -> TransferBlock.Agent
            deploymentBlocked -> TransferBlock.Deployment
            templateBlocked -> TransferBlock.Template
            else -> null
        }
    }

internal val WorkspaceAgent.hasFiles get() = operatingSystem != "windows"
