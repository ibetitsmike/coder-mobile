package com.coder.agents.ui

import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import com.coder.agents.R

@Composable
internal fun BackButton(onClick: () -> Unit, enabled: Boolean = true) {
    IconButton(onClick, enabled = enabled) {
        Icon(painterResource(R.drawable.ic_back), stringResource(R.string.back))
    }
}
