package com.coder.agents.auth

import org.json.JSONArray
import org.json.JSONObject

// The active selection and the rotated credentials share a single encrypted AtomicFile.
internal class Deployments(val active: Account? = null, val others: List<Account> = emptyList()) {
    val accounts get() = listOfNotNull(active) + others

    fun select(account: Account): Deployments {
        return Deployments(account, accounts.filterNot { it.origin == account.origin })
    }

    fun withoutActive() = Deployments(null, others)

    fun encode(): JSONObject? {
        if (active == null && others.isEmpty()) return null
        return JSONObject().put("active", active?.encode())
            .put("others", JSONArray(others.map { it.encode() }))
    }

    companion object {
        fun decode(data: JSONObject?): Deployments {
            if (data == null) return Deployments()
            if (data.has("origin")) return Deployments(Account.decode(data))
            val saved = data.getJSONArray("others")
            return Deployments(data.optJSONObject("active")?.let(Account::decode),
                List(saved.length()) { Account.decode(saved.getJSONObject(it)) })
        }
    }
}
