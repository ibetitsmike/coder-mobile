package com.coder.agents.ui

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.coder.agents.R
import com.coder.agents.ui.theme.CoderTheme

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun <T> ChoiceField(
    label: String?,
    options: List<T>,
    current: T?,
    text: @Composable (T) -> String,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    // A disabled option stays listed but cannot be picked, like the web's
    // menus (PortForwardButton.tsx:171-205).
    isEnabled: (T) -> Boolean = { true },
    placeholder: String? = null,
    onSelect: (T) -> Unit,
) {
    var expanded by remember(enabled) { mutableStateOf(false) }
    val colors = CoderTheme.colors
    ExposedDropdownMenuBox(expanded, { expanded = it }, modifier) {
        OutlinedTextField(
            value = if (current == null) "" else text(current), onValueChange = {},
            modifier = Modifier.fillMaxWidth().menuAnchor(ExposedDropdownMenuAnchorType.PrimaryNotEditable, enabled),
            enabled = enabled, readOnly = true, singleLine = true,
            label = if (label == null) null else ({ Text(label) }),
            placeholder = if (placeholder == null) null else ({ Text(placeholder) }), textStyle = CoderTheme.type.body,
            shape = RoundedCornerShape(12.dp),
            colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = colors.borderControl,
                focusedBorderColor = colors.contentLink, focusedLabelColor = colors.contentLink),
            trailingIcon = { ExposedDropdownMenuDefaults.TrailingIcon(expanded) },
        )
        ExposedDropdownMenu(expanded, onDismissRequest = { expanded = false },
            containerColor = colors.surfaceRaised) {
            for (option in options) DropdownMenuItem(
                text = { Text(text(option), style = CoderTheme.type.body) },
                modifier = Modifier.semantics { selected = option == current },
                enabled = isEnabled(option),
                trailingIcon = { if (option == current) Icon(painterResource(R.drawable.ic_check), null) },
                onClick = { expanded = false; if (option != current) onSelect(option) },
            )
        }
    }
}
