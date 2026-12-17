package com.vintagecam.android

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
fun PhotoProjectsDialog(onClose: () -> Unit, onOpen: (android.net.Uri, EditRecipe) -> Unit) {
    val context = LocalContext.current
    val store = remember(context) { PhotoProjects(context.applicationContext) }
    val scope = rememberCoroutineScope()
    var projects by remember { mutableStateOf(emptyList<PhotoProject>()) }
    var editing by remember { mutableStateOf<PhotoProject?>(null) }
    var deleting by remember { mutableStateOf<PhotoProject?>(null) }
    var name by remember { mutableStateOf("") }
    var error by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(Unit) { projects = withContext(Dispatchers.IO) { store.list() } }
    fun change(action: () -> Unit) {
        scope.launch {
            try {
                withContext(Dispatchers.IO) { action() }
                projects = withContext(Dispatchers.IO) { store.list() }
            } catch (e: Exception) { error = e.message ?: "No se pudo actualizar el proyecto." }
        }
    }
    AlertDialog(onDismissRequest = onClose, title = { Text("Proyectos de fotos") },
        text = {
            if (projects.isEmpty()) Text("Guarda un proyecto desde el editor.")
            else LazyColumn(Modifier.heightIn(max = androidx.compose.ui.unit.Dp(360f))) {
                items(projects, key = { it.id }) { project ->
                    Column {
                        Text(project.name)
                        Row {
                            TextButton(onClick = {
                                scope.launch {
                                    try {
                                        val (uri, recipe) = withContext(Dispatchers.IO) { store.open(project.id) }
                                        onOpen(uri, recipe); onClose()
                                    } catch (e: Exception) { error = e.message ?: "No se pudo abrir el proyecto." }
                                }
                            }) { Text("Abrir") }
                            TextButton(onClick = { name = project.name; editing = project }) { Text("Renombrar") }
                            TextButton(onClick = { deleting = project }) { Text("Eliminar") }
                        }
                    }
                }
            }
        }, confirmButton = { TextButton(onClick = onClose) { Text("Cerrar") } })
    editing?.let { project ->
        AlertDialog(onDismissRequest = { editing = null }, title = { Text("Renombrar") },
            text = { OutlinedTextField(value = name, onValueChange = { name = it }) },
            confirmButton = { TextButton(enabled = name.isNotBlank(), onClick = {
                val value = name; editing = null; change { store.rename(project.id, value) }
            }) { Text("Guardar") } }, dismissButton = { TextButton(onClick = { editing = null }) { Text("Cancelar") } })
    }
    deleting?.let { project ->
        AlertDialog(onDismissRequest = { deleting = null }, title = { Text("Eliminar proyecto") },
            text = { Text("Se eliminará la copia local de este proyecto.") },
            confirmButton = { TextButton(onClick = { deleting = null; change { store.delete(project.id) } }) { Text("Eliminar") } },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text("Cancelar") } })
    }
    error?.let { AlertDialog(onDismissRequest = { error = null }, text = { Text(it) },
        confirmButton = { TextButton(onClick = { error = null }) { Text("Aceptar") } }) }
}

suspend fun savePhotoProject(context: android.content.Context, uri: android.net.Uri, recipe: EditRecipe) =
    withContext(Dispatchers.IO) { PhotoProjects(context.applicationContext).save(uri, recipe) }
