// Spanish message catalogue — the source catalogue. `en.ts` is typed against
// the keys of this object, so adding, renaming or removing a key here makes
// `npm run check` fail until the English catalogue matches.
//
// Conventions:
//   - Keys follow `area_element` (e.g. `login_remember_me`, `nav_overview`,
//     `status_approved`).
//   - One complete message per key: components never concatenate fragments.
//     A message that needs parameters is a function:
//     `cameras_detected: (n: number) => n === 1 ? '1 cámara' : `${n} cámaras``.
//   - Language-dependent logic (plurals, gender agreement) lives in the
//     entry, never in the component.
//   - Text that is the same in every language (brand names, acronyms, units)
//     is not catalogued: it stays in the component.
//
// Version: 0.4.1

import { formatCount } from '../format-count';
import { formatBytes } from '../format-bytes';

// The ordinal of Cola's sections (0.3.1): 1 to 3.
const ORDINALS_ES = ['Primero', 'Segundo', 'Tercero'];
const ordinalEs = (n: number) => ORDINALS_ES[n - 1] ?? String(n);

// Counts of the adoption messages (NEH-419), singular and plural.
const adoptRecordsEs = (n: number) =>
	n === 1 ? '1 registro' : `${formatCount(n, 'es')} registros`;
const adoptImagesEs = (n: number) => (n === 1 ? '1 imagen' : `${formatCount(n, 'es')} imágenes`);
const adoptGroupsEs = (n: number) => (n === 1 ? '1 grupo' : `${formatCount(n, 'es')} grupos`);

export const es = {
	// ── Common (shared across screens) ───────────────────────────────────────
	common_username_label: 'Usuario',
	common_password_label: 'Contraseña',
	common_show_password: 'Mostrar contraseña',
	common_hide_password: 'Ocultar contraseña',
	common_close: 'Cerrar',
	common_loading: 'Cargando',
	common_loading_ellipsis: 'Cargando…',
	common_cancel: 'Cancelar',
	common_save_changes: 'Guardar cambios',
	common_edit: 'Editar',
	common_delete: 'Eliminar',
	common_actions: 'Acciones',
	common_status: 'Estado',
	common_retry: 'Reintentar',
	common_user: 'Usuario',
	common_irreversible: 'Esta acción no se puede deshacer.',
	common_capture: 'Capturar',
	common_email: 'Correo electrónico',
	common_confirm_password: 'Confirmar contraseña',
	// The rule every new password is held to (lib/password-rule.ts), shown by the three forms that set one.
	common_password_too_short: (min: number) =>
		`La contraseña debe tener al menos ${min} caracteres.`,
	record_fallback_title: (id: number | string) => `Registro #${id}`,
	common_filters: 'Filtros',
	common_saving: 'Guardando…',
	common_deleting: 'Eliminando…',
	common_creating: 'Creando…',
	common_confirm: 'Confirmar',
	common_save: 'Guardar',

	// ── Login ────────────────────────────────────────────────────────────────
	login_username_placeholder: 'Ingresa tu usuario',
	login_password_placeholder: 'Ingresa tu contraseña',
	login_remember_me: 'Recuérdame',
	login_language_title: 'Elige tu idioma',
	login_language_desc:
		'Captua te muestra la interfaz en este idioma cada vez que inicias sesión, desde cualquier dispositivo. Puedes cambiarlo en Configuración › Idioma.',
	login_forgot_link: '¿Olvidaste tu contraseña?',
	login_forgot_dialog_aria: 'Recuperación de contraseña',
	login_forgot_title: 'Recuperar contraseña',
	login_forgot_message: 'Para recuperar tu contraseña, comunícate con el responsable del proyecto.',
	login_submit: 'Iniciar sesión',
	login_submit_loading: 'INICIAR SESIÓN',
	login_connected: 'Servidor conectado',
	login_offline: 'Sin conexión con el servidor',
	login_error_fill_all_fields: 'Por favor completa todos los campos',
	login_error_bad_credentials: 'Usuario o contraseña incorrectos',
	login_error_account_inactive: 'Esta cuenta está desactivada. Un administrador puede reactivarla.',
	login_error_unknown_role:
		'Tu cuenta tiene un rol que la aplicación no reconoce. Avisa al administrador.',
	login_error_backend_unavailable:
		'No se pudo conectar con el servidor. Puede que todavía no esté listo: espera unos segundos e intenta de nuevo.',
	login_error_locked_out: (minutes: number) =>
		minutes === 1
			? 'Demasiados intentos fallidos. Espera 1 minuto e intenta de nuevo.'
			: `Demasiados intentos fallidos. Espera ${minutes} minutos e intenta de nuevo.`,
	login_error_locked_out_unknown:
		'Demasiados intentos fallidos. Espera unos minutos e intenta de nuevo.',
	login_error_account_locked: (minutes: number) =>
		minutes === 1
			? 'Demasiados intentos fallidos con esta cuenta. Espera 1 minuto e intenta de nuevo.'
			: `Demasiados intentos fallidos con esta cuenta. Espera ${minutes} minutos e intenta de nuevo.`,
	login_error_account_locked_unknown:
		'Demasiados intentos fallidos con esta cuenta. Espera unos minutos e intenta de nuevo.',
	login_error_device_locked: (minutes: number) =>
		minutes === 1
			? 'Demasiados intentos fallidos desde este dispositivo. Espera 1 minuto e intenta de nuevo. Mientras tanto, nadie puede iniciar sesión aquí.'
			: `Demasiados intentos fallidos desde este dispositivo. Espera ${minutes} minutos e intenta de nuevo. Mientras tanto, nadie puede iniciar sesión aquí.`,
	login_error_device_locked_unknown:
		'Demasiados intentos fallidos desde este dispositivo. Espera unos minutos e intenta de nuevo. Mientras tanto, nadie puede iniciar sesión aquí.',

	// ── Session ──────────────────────────────────────────────────────────────
	session_validating: 'Verificando sesión…',
	session_backend_waiting: 'Esperando respuesta del servidor…',
	session_backend_waiting_detail:
		'Si acabas de encender el equipo, el servidor puede tardar unos segundos en responder. Captua seguirá intentando conectarse y continuará en cuanto lo logre.',

	// ── Navigation (dashboard) ───────────────────────────────────────────────
	nav_section_main: 'PRINCIPAL',
	nav_section_system: 'SISTEMA',
	nav_overview: 'Resumen',
	nav_projects: 'Proyectos',
	nav_users: 'Usuarios',
	nav_settings: 'Configuración',
	nav_collapse_sidebar: 'Contraer el menú lateral',
	nav_expand_sidebar: 'Expandir el menú lateral',
	nav_queue: 'Cola',
	nav_retakes: 'Por recapturar',
	nav_retakes_count: (n: number) =>
		n === 1 ? '1 registro por recapturar' : `${formatCount(n, 'es')} registros por recapturar`,
	// ── First-run guided tour (NEH-95) ────────────────────────────────────────
	// Tú, like the rest of the interface. The step texts name controls as the
	// operator sees them: several are icons without a visible label.
	nav_help: 'Ayuda',
	tour_aria: 'Recorrido guiado',
	tour_skip: 'Saltar el recorrido',
	tour_next: 'Paso siguiente',
	tour_prev: 'Paso anterior',
	tour_finish: 'Terminar',

	tour_s1_title: 'Crear un proyecto',
	tour_s1_where: 'Ve a Proyectos › Nuevo proyecto.',
	tour_s1_body:
		'Un proyecto agrupa lo que se va a digitalizar de un mismo fondo. Agrupa uno o varios volúmenes.',
	tour_s2_title: 'Crear un volumen',
	tour_s2_where: 'Ve a Proyectos › tu proyecto › Nuevo volumen.',
	tour_s2_body:
		'Cada libro, caja o legajo es un volumen que hace parte de un proyecto. Las imágenes se guardan dentro.',
	tour_s3_title: 'Capturar',
	tour_s3_where: 'Ve a Proyectos › tu proyecto › tu volumen › Capturar.',
	tour_s3_body: 'Desde aquí se abre la pantalla de captura de este volumen.',
	tour_s4_title: 'Pasar a revisión',
	tour_s4_where: 'Ve a Proyectos › tu proyecto › tu volumen › Enviar a revisión.',
	tour_s4_body:
		'Cuando termines de capturar, envía el volumen a revisión. Antes de enviarlo puedes corregir las capturas y la nomenclatura.',
	tour_s5_title: 'Revisar y aprobar',
	tour_s5_where: 'Ve a Proyectos › tu proyecto › tu volumen.',
	tour_s5_body:
		'Aprueba las páginas que estén bien y rechaza, con el motivo, las que haya que repetir. Para aprobar, abre la vista libro (ícono del libro abierto, en la barra derecha) y luego Anotaciones (globo de diálogo, en la barra izquierda). Solo pueden aprobar los roles Revisor y Administrador.',
	tour_s6_title: 'Exportar',
	tour_s6_where:
		'Ve a Proyectos › tu proyecto › tu volumen y presiona el ícono de la caja de archivo, el último de la barra derecha.',
	tour_s6_body: 'Con todo aprobado, el volumen se empaqueta y queda disponible para descargarlo.',
	// Without projects (NEH-318): no project step, and every route from Volúmenes.
	tour_s2_vol_title: 'Crear un volumen',
	tour_s2_vol_where: 'Ve a Volúmenes › Nuevo volumen.',
	tour_s2_vol_body: 'Cada libro, caja o legajo es un volumen. Las imágenes se guardan dentro.',
	// Fisqua mode: volumes come from Fisqua's queue, so the step points at Cola.
	// Then capture from Cola, and Fisqua's review in place of approve and export.
	tour_s2_fisqua_title: 'Elegir un volumen',
	tour_s2_fisqua_where: 'Ve a Cola.',
	tour_s2_fisqua_body: 'Los volúmenes vienen de la cola de Fisqua. Elige un volumen en Cola.',
	tour_s3_fisqua_title: 'Capturar',
	tour_s3_fisqua_body:
		'En Cola, presiona Capturar al lado del volumen que elegiste. Así vas directo a la pantalla de captura, sin pasar por la página del volumen.',
	tour_s5_fisqua_title: 'Ver cómo va la revisión',
	tour_s5_fisqua_body:
		'La revisión la hace Fisqua. En la barra de arriba de la página del volumen ves en qué estado está, por ejemplo: "Fisqua está revisando la captura del volumen". Si Fisqua pide volver a capturar algunos registros, los encuentras en Por recapturar.',
	tour_s3_where_vol: 'Ve a Volúmenes › tu volumen › Capturar.',
	tour_s4_where_vol: 'Ve a Volúmenes › tu volumen › Enviar a revisión.',
	tour_s5_where_vol: 'Ve a Volúmenes › tu volumen.',
	tour_s6_where_vol:
		'Ve a Volúmenes › tu volumen y presiona el ícono de la caja de archivo, el último de la barra derecha.',

	nav_logout: 'Salir',

	// ── Record statuses ──────────────────────────────────────────────────────
	status_captured: 'Capturado',
	status_in_review: 'En revisión',
	status_rejected: 'Rechazado',
	status_approved: 'Aprobado',
	// Fisqua's third QC decision (contract 1.6).
	status_excluded: 'Excluido',
	status_excluded_hint:
		'Fisqua excluyó este registro porque no es una página del volumen. No hay que volver a capturarlo.',
	excluded_note_label: 'Motivo:',

	// ── Roles ────────────────────────────────────────────────────────────────
	role_admin: 'Administrador',
	role_operator: 'Operario',
	role_reviewer: 'Revisor',
	role_testing: 'Pruebas',
	testing_badge: 'Pruebas',
	role_admin_desc: 'Gestión completa del sistema',
	role_operator_desc: 'Digitalización de documentos',
	role_reviewer_desc: 'Control de calidad',

	// ── Camera statuses (shared) ─────────────────────────────────────────────
	camera_not_detected: 'No detectada',

	// ── Dashboard (overview) ─────────────────────────────────────────────────
	dash_greeting: (name: string) => `¡Hola ${name}!`,
	dash_greeting_fallback: 'bienvenido',
	dash_subtitle_cameras: 'Estado del equipo, volúmenes en curso y actividad.',
	// For a role without the camera block (the reviewer).
	dash_subtitle_no_cameras: 'Volúmenes en curso y actividad.',
	dash_attention_title: 'Por resolver',
	// "Por resolver": volumes sent to review before with new records not
	// sent (NEH-457). The row's button is col_handover_confirm_submit.
	dash_unsent_title: (n: number) =>
		n === 1
			? '1 volumen tiene registros que no se han enviado a revisión'
			: `${formatCount(n, 'es')} volúmenes tienen registros que no se han enviado a revisión`,
	dash_unsent_body:
		'Estos registros ya están capturados, pero nadie puede revisarlos hasta que los envíes a revisión.',
	dash_unsent_list_title: 'Volúmenes con registros por enviar',
	dash_unsent_count: (n: number) =>
		n === 1 ? '1 registro nuevo' : `${formatCount(n, 'es')} registros nuevos`,
	dash_unsent_send_label: (name: string) => `Enviar a revisión los registros nuevos de ${name}`,
	dash_unsent_sent: (name: string, n: number) =>
		n === 1
			? `Se envió a revisión 1 registro de ${name}.`
			: `Se enviaron a revisión ${formatCount(n, 'es')} registros de ${name}.`,
	// Storage alert: fragments around the <strong> and the link to Settings
	// (the link text reuses nav_settings).
	dash_storage_alert_p1: 'El almacenamiento está al ',
	dash_storage_alert_p2: (used: string, total: string) => ` (${used} / ${total}). Revisa la `,
	dash_storage_alert_p3: ' para liberar espacio.',
	dash_storage_alert_ask_admin: (used: string, total: string) =>
		` (${used} / ${total}). Pide a un administrador o a un operario que libere espacio.`,
	// After the storage sentence, admin and operator: the total of GET /system/storage/freeable.
	dash_storage_can_free: (bytes: number) => `Puedes liberar ${formatBytes(bytes, 'es')}.`,
	dash_kpi_active_projects: 'Proyectos activos',
	dash_kpi_collections: 'Volúmenes',
	dash_kpi_total_records: 'Total registros',
	dash_kpi_failed: 'No se pudo cargar esta cifra.',
	dash_in_progress: 'Digitalizaciones en curso',
	dash_col_volume: 'Volumen',
	dash_col_project: 'Proyecto',
	dash_col_last_activity: 'Última modificación',
	dash_col_actions: 'Acciones',
	// Board or table view of the "in progress" block
	dash_view_label: 'Vista',
	dash_view_board: 'Tablero',
	dash_view_table: 'Tabla',
	dash_col_progress: 'Avance',
	dash_records_count: (n: number) => (n === 1 ? '1 registro' : `${formatCount(n, 'es')} registros`),
	dash_stage_capture: 'En captura',
	dash_stage_capture_desc: 'Volúmenes con registros que todavía no están en revisión.',
	dash_stage_recapture: 'Por recapturar',
	dash_stage_recapture_desc: 'Volúmenes con imágenes rechazadas que hay que volver a capturar.',
	dash_stage_review: 'En revisión',
	dash_stage_review_desc: 'Volúmenes con registros pendientes de revisión.',
	dash_stage_approved: 'Aprobado',
	dash_stage_approved_desc: 'Volúmenes con todos los registros aprobados, listos para exportar.',
	dash_progress_load_error: 'No se pudo cargar el avance de los volúmenes',
	// The camera by its confirmed role (`left` is the right camera), and by
	// its number when no role is confirmed.
	dash_camera_left: 'Cámara derecha',
	dash_camera_right: 'Cámara izquierda',
	dash_camera_n: (n: number) => `Cámara ${n}`,
	// Detail shown after a test capture's failure line and a colon, hence lowercase.
	dash_camera_capture_not_connected: 'la cámara no está conectada',
	dash_camera_capture_timeout: 'la cámara no entregó la imagen a tiempo',
	dash_camera_missing_hint: (side: string) =>
		`${side}: no se detecta. Revisa que la cámara esté encendida y conectada, y luego presiona "Reconectar cámaras".`,
	dash_camera_missing_title: 'Captua no detecta una de las cámaras.',
	dash_cameras_none_title: 'Captua no detecta ninguna cámara.',
	dash_cameras_none_hint:
		'Revisa que las dos cámaras estén encendidas y conectadas, y luego presiona "Reconectar cámaras".',
	// A listed camera the unit cannot capture with (the device list's `error`).
	dash_camera_unusable_badge: 'No se puede capturar',
	dash_camera_unusable_title: 'Captua no puede capturar con una de las cámaras.',
	dash_camera_unusable_title_both: 'Captua no puede capturar con ninguna de las dos cámaras.',
	dash_camera_unusable_body:
		'La cámara está conectada, pero Captua no puede capturar con ella. Para ver el motivo, presiona "Revisar cámaras".',
	dash_camera_unusable_body_both:
		'Las dos cámaras están conectadas, pero Captua no puede capturar con ellas. Para ver el motivo, presiona "Revisar cámaras".',
	dash_camera_reconnect: 'Reconectar cámaras',
	dash_camera_reconnect_error: 'No se pudo reconectar',

	// ── Activity calendar ────────────────────────────────────────────────────
	dash_cal_title: 'Calendario de actividad',
	dash_cal_view: 'Vista',
	dash_cal_view_captures: 'Capturas',
	dash_cal_view_reviews: 'Revisiones',
	dash_cal_subtitle_captures: 'Imágenes capturadas por día en los últimos seis meses',
	dash_cal_subtitle_reviews: 'Registros aprobados o rechazados por día en los últimos seis meses',
	dash_cal_map_captures: 'Imágenes capturadas por día',
	dash_cal_map_reviews: 'Registros revisados por día',
	dash_cal_weekday_mon: 'lun',
	dash_cal_weekday_wed: 'mié',
	dash_cal_weekday_fri: 'vie',
	dash_cal_less: 'Menos',
	dash_cal_more: 'Más',
	dash_cal_day_captures: (n: number, date: string) =>
		n === 1
			? `1 imagen capturada el ${date}`
			: `${formatCount(n, 'es')} imágenes capturadas el ${date}`,
	dash_cal_day_reviews: (n: number, date: string) =>
		n === 1
			? `1 registro revisado el ${date}`
			: `${formatCount(n, 'es')} registros revisados el ${date}`,
	dash_cal_days_captures: 'Días con capturas',
	dash_cal_total_captures: 'Imágenes capturadas',
	dash_cal_days_reviews: 'Días con revisiones',
	dash_cal_total_reviews: 'Registros revisados',
	dash_cal_error: 'No se pudo cargar el calendario de actividad.',

	// ── Settings ─────────────────────────────────────────────────────────────
	config_subtitle: 'Parámetros del sistema de digitalización',
	config_section_language: 'Idioma',
	config_section_capture_key: 'Tecla de captura',
	config_capture_key_error: 'No se pudo guardar la tecla de captura. Intenta de nuevo.',
	config_language_mine_label: 'Tu idioma',
	config_language_mine_desc:
		'El idioma en que Captua te muestra la interfaz, en cualquier dispositivo desde el que inicies sesión. Al cambiarlo, Captua recarga la página para aplicarlo, sin cerrar tu sesión.',
	config_language_unit_label: 'Idioma del equipo',
	config_language_unit_desc:
		'El idioma de la página de inicio de sesión. Cada persona elige el suyo la primera vez que inicia sesión.',
	config_language_error: 'No se pudo guardar el idioma. Intenta de nuevo.',
	config_section_storage: 'Almacenamiento',
	// Fragments around the <strong>{percentage}%</strong>
	config_storage_alert_pre: 'El almacenamiento está al ',
	config_storage_alert_post: '. Se recomienda liberar espacio o expandir la capacidad.',
	config_storage_used: 'Almacenamiento usado',
	config_storage_primary: 'Almacenamiento primario',
	config_storage_primary_desc: 'Ruta donde se guardan las imágenes',
	config_badge_external: 'externo',
	config_badge_experimental: 'experimental',
	config_badge_active: 'activo',
	config_storage_device: 'Unidad de almacenamiento',
	config_storage_device_desc:
		'Conecta un disco USB o una tarjeta SD para guardar allí las imágenes',
	config_external_active_pre:
		'Almacenamiento externo activo. Captua guarda las imágenes nuevas en ',
	config_storage_override_invalid:
		'La configuración del almacenamiento externo no es válida y no se pudo leer. Captua usa el almacenamiento interno.',
	config_restore_progress: 'Restaurando…',
	config_restore_default: 'Restaurar predeterminado',
	config_experimental_lead: 'Función experimental.',
	config_experimental_body:
		'La compatibilidad depende del formato del dispositivo (exFAT, ext4). Los discos formateados para Windows (NTFS) o macOS (APFS) pueden no funcionar correctamente. No uses la unidad como única copia de seguridad.',
	config_new_projects_note:
		'Mientras una unidad externa esté activa, Captua guarda en ella todas las imágenes nuevas, incluidas las de los volúmenes que empezaste en el almacenamiento interno. Activa una unidad o vuelve al almacenamiento interno solo entre un volumen y otro; si cambias con un volumen a medias, sus imágenes quedan repartidas en dos discos.',
	config_detecting_devices: 'Detectando dispositivos…',
	config_no_partitions: 'No se detectaron particiones disponibles.',
	config_not_mounted: 'no montado',
	config_activating: 'Activando…',
	config_activate: 'Activar',
	config_in_use: '✓ En uso',
	config_unmount_tooltip: 'Desmontar de forma segura antes de desconectar',
	config_unmounting: 'Desmontando…',
	config_unmount: 'Desmontar',
	config_mounting: 'Montando…',
	config_mount: 'Montar',
	config_refresh_list: 'Actualizar lista',
	config_err_read_devices: 'No se pudieron leer los dispositivos.',
	config_mounted_at: (mountpoint: string) => `Montado correctamente en ${mountpoint}.`,
	config_unknown_location: 'directorio desconocido',
	config_err_mount: 'Error al montar el dispositivo.',
	config_storage_active: (path: string) => `Almacenamiento activo: ${path}`,
	// NEH-380: the storage reserve (CAPTUA_STORAGE_RESERVE_GB) and the list of
	// volumes that can be freed, in Settings > Almacenamiento.
	config_storage_reserve: (gb: string) =>
		`Captua deja siempre libres ${gb} GB para seguir funcionando.`,
	config_freeable_title: 'Volúmenes con espacio por liberar',
	config_freeable_intro:
		'Todos los archivos de estos volúmenes ya están verificados en la copia externa, así que puedes quitarlos de la tarjeta sin perderlos. La lista va de mayor a menor espacio por liberar.',
	config_freeable_space: (bytes: number): string => `${formatBytes(bytes, 'es')} por liberar`,
	config_freeable_total: (volumes: number, bytes: number): string =>
		volumes === 1
			? `1 volumen, ${formatBytes(bytes, 'es')} por liberar en total`
			: `${formatCount(volumes, 'es')} volúmenes, ${formatBytes(bytes, 'es')} por liberar en total`,
	config_freeable_free: 'Liberar espacio',
	config_freeable_free_aria: (name: string) => `Liberar espacio: ${name}`,
	config_freeable_empty:
		'Por ahora ningún volumen tiene espacio por liberar. Se puede liberar el espacio de un volumen cuando todos sus archivos están verificados en la copia externa.',
	config_freeable_error:
		'Captua no pudo revisar qué volúmenes tienen espacio por liberar. Intenta de nuevo en un momento.',
	config_freeable_mode_off:
		'En el modo actual, Captua guarda los archivos de imagen solo en este equipo, así que no se puede liberar espacio de ningún volumen.',
	config_freeable_unsent: (n: number): string =>
		n === 1
			? 'Captua deja fuera de la lista 1 volumen porque tiene registros que no se han enviado a revisión. Puedes liberar su espacio después de enviarlos.'
			: `Captua deja fuera de la lista ${formatCount(n, 'es')} volúmenes porque tienen registros que no se han enviado a revisión. Puedes liberar su espacio después de enviarlos.`,
	config_err_activate: 'Error al activar el almacenamiento.',
	config_err_unmount: 'Error al desmontar el dispositivo.',
	config_restored_default: 'Restaurado al almacenamiento predeterminado.',
	config_err_restore: 'Error al restaurar.',
	config_camera_backend: 'Sistema de captura',
	config_camera_backend_desc:
		'El controlador de cámara que Captua usa en este equipo. Un administrador elige el tipo de cámara en Configuración › Cámaras.',
	config_camera_backend_unknown: 'No disponible',
	// NEH-186: el aviso mientras el equipo no responde (UnitNotAnswering).
	unit_not_answering: 'El equipo no responde. Puede que lo que ves en pantalla no esté al día.',
	unit_not_answering_reload: 'Recargar',
	// NEH-252/348: el tipo de cámara que usa el equipo (Configuración >
	// Cámaras, Diagnóstico y el panel de cámaras de la pantalla de captura).
	// Los nombres de los controladores (picamera2, gphoto2, chdk) solo
	// aparecen en Diagnóstico, junto a estos.
	config_section_cameras: 'Cámaras',
	camera_kind_picamera2: 'Cámaras Pi',
	camera_kind_gphoto2: 'Cámaras DSLR de Canon',
	camera_kind_chdk: 'Cámaras Canon A2500 (CHDK)',
	camera_kind_count_picamera2: (n: number) => (n === 1 ? '1 cámara Pi' : `${n} cámaras Pi`),
	camera_kind_count_gphoto2: (n: number) =>
		n === 1 ? '1 cámara DSLR de Canon' : `${n} cámaras DSLR de Canon`,
	camera_kind_count_chdk: (n: number) =>
		n === 1 ? '1 cámara Canon A2500 (CHDK)' : `${n} cámaras Canon A2500 (CHDK)`,
	camera_kind_mismatch: (set: string, connected: string, n: number) =>
		`Este equipo está configurado para ${set.charAt(0).toLowerCase()}${set.slice(1)}, pero hay ${connected} ${n === 1 ? 'conectada' : 'conectadas'}.`,
	camera_kind_no_driver: (connected: string, n: number) =>
		`Hay ${connected} ${n === 1 ? 'conectada' : 'conectadas'}, pero este equipo no tiene el controlador para ese tipo de cámara.`,
	camera_kind_mixed: (parts: string[]) =>
		`Hay conectadas cámaras de ${parts.length === 2 ? 'dos' : 'tres'} tipos: ${
			parts.length === 2
				? `${parts[0]} y ${parts[1]}`
				: `${parts.slice(0, -1).join(', ')} y ${parts[parts.length - 1]}`
		}. Captua usa un solo tipo a la vez.`,
	camera_kind_ignored_environment: (value: string) =>
		`La configuración de instalación del equipo indica un tipo de cámara que Captua no reconoce ("${value}"). Captua no usó ese valor y eligió el tipo de cámara de la misma manera que cuando no se indica ninguno.`,
	camera_kind_notice_link: 'Elige el tipo de cámara en Configuración',
	camera_kind_notice_tell_admin: 'Avisa al administrador.',
	camera_kind_desc:
		'Qué tipo de cámara usa Captua en este equipo y qué cámaras están conectadas ahora.',
	camera_kind_in_use: 'En uso',
	camera_kind_source_stored: 'Un administrador eligió este tipo.',
	camera_kind_source_environment: 'La configuración de instalación del equipo indica este tipo.',
	camera_kind_source_detected:
		'Captua eligió este tipo según las cámaras que estaban conectadas en el último inicio.',
	camera_kind_source_last_used:
		'En el último inicio, Captua no pudo deducir de las cámaras conectadas qué tipo usar, así que siguió con el que usaba antes.',
	camera_kind_source_default:
		'En el último inicio, Captua no pudo deducir de las cámaras conectadas qué tipo usar, y no había usado ninguno antes, así que usa cámaras Pi.',
	camera_kind_connected: 'Conectadas ahora',
	camera_kind_count_unknown: 'no se sabe',
	camera_kind_err_load:
		'Captua no pudo consultar qué tipo de cámara usa este equipo. Vuelve a intentarlo en un momento.',
	camera_kind_choose_legend: 'Tipo de cámara',
	camera_kind_follow: 'Según las cámaras conectadas',
	camera_kind_follow_desc:
		'En cada inicio, Captua usa el tipo de las cámaras que estén conectadas en ese momento.',
	camera_kind_lacks_driver: 'Este equipo no tiene el controlador para estas cámaras.',
	camera_kind_confirm_title: '¿Reiniciar Captua?',
	camera_kind_confirm_body:
		'Para aplicar el cambio hay que reiniciar Captua. Nadie podrá capturar durante alrededor de un minuto.',
	camera_kind_confirm_btn: 'Reiniciar Captua',
	camera_kind_pending: (name: string) =>
		`Hay un reinicio pendiente. Después del reinicio, Captua usará ${name.charAt(0).toLowerCase()}${name.slice(1)}.`,
	camera_kind_pending_follow:
		'Hay un reinicio pendiente. Después del reinicio, Captua usará el tipo de las cámaras que estén conectadas.',
	camera_kind_restart_now: 'Reiniciar ahora',
	camera_kind_restart_needed:
		'El cambio quedó guardado, pero no se pudo reiniciar Captua. Reinicia el equipo para aplicarlo.',
	camera_kind_refused_busy_capturing:
		'Hay una captura en curso. Vuelve a intentarlo cuando termine.',
	camera_kind_refused_offsite_job_running:
		'Se está liberando o restaurando un volumen. Vuelve a intentarlo cuando termine.',
	camera_kind_refused_backend_restarting:
		'Hay un reinicio de Captua en curso. Vuelve a intentarlo en un minuto.',
	camera_kind_refused_driver_unavailable: 'Este equipo no tiene el controlador para estas cámaras.',
	camera_kind_refused_other: 'Captua no pudo guardar el cambio. Vuelve a intentarlo en un momento.',
	diag_camera_kind: 'Tipo de cámara en uso',
	diag_camera_kind_source: 'Por qué',
	diag_camera_kind_stored: 'Opción guardada',
	diag_camera_kind_stored_none: 'Ninguna: Captua usa el tipo de las cámaras conectadas',
	diag_camera_kind_connected: 'Cámaras conectadas',
	diag_camera_kind_available: 'Controladores de cámara instalados en este equipo',
	diag_camera_kind_available_none: 'Ninguno',
	config_section_diagnostics: 'Diagnóstico',
	// Not "registro": in this interface a registro is a record.
	config_system_logs: 'Actividad del sistema',
	config_system_logs_desc: (n: number): string =>
		`Los ${n} eventos más recientes, del más nuevo al más antiguo.`,
	config_logs_loading: 'Cargando actividad reciente…',
	config_logs_empty: 'Sin actividad registrada todavía.',
	config_err_logs: 'No se pudo cargar la actividad del sistema.',
	// Activity log message templates (fragments around the bold actor or
	// subject; in Spanish the gender agrees with the noun)
	// The wording of each event in System activity (NEH-452), by its action.
	log_event_login_success: (a: string): string => `${a} inició sesión.`,
	log_event_login_failed: (a: string): string => `Intento fallido de iniciar sesión como ${a}.`,
	log_event_login_throttled: (a: string): string =>
		`Captua rechazó un inicio de sesión como ${a} por demasiados intentos fallidos.`,
	log_event_user_created: (a: string, s: string): string => `${a} creó la cuenta ${s}.`,
	log_event_user_deleted: (a: string, s: string): string => `${a} eliminó la cuenta ${s}.`,
	log_event_user_activated: (a: string, s: string): string => `${a} activó la cuenta ${s}.`,
	log_event_user_deactivated: (a: string, s: string): string => `${a} desactivó la cuenta ${s}.`,
	log_event_user_password_set: (a: string, s: string): string =>
		`${a} le asignó una contraseña nueva a ${s}.`,
	log_event_user_password_changed: (a: string): string => `${a} cambió su propia contraseña.`,
	log_event_testing_account_created: (a: string, s: string): string =>
		`${a} creó la cuenta de pruebas ${s}.`,
	log_event_testing_account_changed: (a: string, s: string): string =>
		`${a} cambió la cuenta de pruebas ${s}.`,
	log_event_project_created: (a: string, s: string): string => `${a} creó el proyecto ${s}.`,
	log_event_project_deleted: (a: string, s: string): string => `${a} eliminó el proyecto ${s}.`,
	log_event_project_rename_not_completed:
		'Captua no pudo terminar de cambiarle el nombre a un proyecto.',
	log_event_default_project_set: (a: string, s: string): string =>
		`${a} fijó ${s} como proyecto predeterminado.`,
	log_event_collection_created: (a: string, s: string): string => `${a} creó el volumen ${s}.`,
	log_event_volume_created_override: (a: string, s: string): string =>
		`${a} creó el volumen ${s} en el equipo, aunque en el equipo los volúmenes vienen de la cola de Fisqua.`,
	log_event_collection_renamed: (a: string, s: string): string =>
		`${a} le cambió el nombre al volumen ${s}.`,
	log_event_volume_code_override: (a: string, s: string): string =>
		`${a} cambió el código del volumen ${s}, aunque en el equipo los volúmenes vienen de la cola de Fisqua.`,
	log_event_collection_moved: (a: string, s: string): string => `${a} movió el volumen ${s}.`,
	log_event_collections_moved: (a: string, s: string): string =>
		`${a} movió volúmenes de un proyecto a otro: ${s}.`,
	log_event_collection_deleted: (a: string, s: string): string => `${a} eliminó el volumen ${s}.`,
	log_event_collection_promoted: (a: string, s: string): string =>
		`${a} envió el volumen ${s} a revisión.`,
	log_event_collection_taken_back: (a: string, s: string): string =>
		`${a} retiró el volumen ${s} de revisión.`,
	log_event_images_renumbered: (a: string, s: string): string =>
		`${a} renumeró las imágenes del volumen ${s}.`,
	log_event_export_started: (a: string, s: string): string =>
		`${a} inició una exportación del volumen ${s}.`,
	log_event_capture_manifest_exported: (a: string, s: string): string =>
		`${a} exportó el manifiesto de captura de ${s}.`,
	log_event_annotation_deleted: (a: string, s: string): string =>
		`${a} eliminó una anotación (${s}).`,
	log_event_missing_page_marked: (a: string, s: string): string =>
		`${a} marcó una página que falta en el registro ${s}.`,
	log_event_missing_record_closed: (a: string, s: string): string =>
		`${a} cerró la página que falta del registro ${s}.`,
	log_event_missing_record_reopened: (a: string, s: string): string =>
		`${a} reabrió la página que falta del registro ${s}.`,
	log_event_missing_openings_marked: (a: string, s: string): string =>
		`${a} marcó pares de páginas que faltan en ${s}.`,
	log_event_digitisation_list_imported: (a: string, s: string): string =>
		`${a} importó la lista de digitalización ${s}.`,
	log_event_list_import_override: (a: string, s: string): string =>
		`${a} importó la lista de digitalización ${s}, aunque en el equipo los volúmenes vienen de la cola de Fisqua.`,
	log_event_digitisation_list_item_marked_done: (a: string, s: string): string =>
		`${a} marcó como terminado un elemento de la lista ${s}.`,
	log_event_digitisation_list_item_unmarked: (a: string, s: string): string =>
		`${a} le quitó la marca de terminado a un elemento de la lista ${s}.`,
	log_event_fisqua_queue_applied: (a: string, s: string): string =>
		`Captua actualizó los volúmenes del equipo con la cola de Fisqua: ${s}.`,
	log_event_fisqua_decisions_applied: (a: string, s: string): string =>
		`Captua aplicó a ${s} las decisiones de revisión de Fisqua.`,
	log_event_fisqua_decisions_stale: (a: string, s: string): string =>
		`Captua no aplicó a ${s} unas decisiones de revisión de Fisqua: se tomaron sobre otra versión del volumen.`,
	log_event_fisqua_object_missing: (a: string, s: string): string =>
		`Fisqua no encontró en la copia externa algunos archivos de ${s} que Captua ya había verificado allí.`,
	log_event_new_volume_started: (a: string, s: string): string =>
		`${a} empezó a capturar el volumen ${s}.`,
	log_event_recapture_volume_completed: (a: string, s: string): string =>
		`${a} terminó las recapturas del volumen ${s}.`,
	log_event_rescan_volume_completed: (a: string, s: string): string =>
		`${a} terminó el reescaneo del volumen ${s}.`,
	log_event_capture_counter_raised: (a: string, s: string): string =>
		`Captua subió el contador de capturas de ${s}.`,
	log_event_capture_format_mismatch: (a: string, s: string): string =>
		`Una cámara capturó en un formato distinto del configurado (${s}).`,
	log_event_volume_rebuilt: (a: string, s: string): string =>
		`Captua reconstruyó los registros de ${s} a partir de sus archivos.`,
	log_event_preview_digests_backfilled: (a: string, s: string): string =>
		`Captua registró los checksums que les faltaban a las vistas previas de ${s}.`,
	log_event_volume_captures_adopted: (a: string, s: string): string =>
		`${a} movió las capturas al volumen ${s}.`,
	log_event_volume_captures_adoption_reverted: (a: string, s: string): string =>
		`Captua dejó de mover las capturas a ${s} y las devolvió a su lugar.`,
	log_event_volume_captures_adoption_finish_pending: (a: string, s: string): string =>
		`Captua movió las capturas a ${s} y dejó el último paso para la próxima vez que arranque.`,
	log_event_volume_captures_adoption_not_restored: (a: string, s: string): string =>
		`Captua no pudo devolver a su lugar algunas capturas que estaba moviendo a ${s}.`,
	log_event_volume_captures_adoption_outcome_unknown: (a: string, s: string): string =>
		`Captua no sabe si terminó de mover las capturas a ${s}.`,
	log_event_volume_captures_adoption_completed_at_startup: (a: string, s: string): string =>
		`Al arrancar, Captua terminó de mover las capturas a ${s}.`,
	log_event_volume_captures_adoption_reverted_at_startup: (a: string, s: string): string =>
		`Al arrancar, Captua devolvió a su lugar las capturas que estaba moviendo a ${s}.`,
	log_event_volume_captures_adoption_unfinished: (a: string, s: string): string =>
		`Captua no pudo ni terminar ni deshacer el movimiento de las capturas a ${s}.`,
	log_event_volume_captures_adoption_repaired: (a: string, s: string): string =>
		`${a} reparó las capturas que quedaron a medio mover a ${s}.`,
	log_event_volume_freed: (a: string, s: string): string =>
		`Se liberó en la tarjeta el espacio del volumen ${s}.`,
	log_event_volume_restored: (a: string, s: string): string =>
		`Se restauraron en la tarjeta archivos del volumen ${s} desde la copia externa.`,
	log_event_volume_kept_on_unit: (a: string, s: string): string =>
		`${a} eligió conservar solo en el equipo las imágenes del volumen ${s}.`,
	log_event_volume_released_from_unit: (a: string, s: string): string =>
		`${a} dejó de conservar las imágenes del volumen ${s} solo en el equipo.`,
	log_event_kept_volumes_kept: (a: string): string =>
		`Al salir del modo "Solo en el escáner", ${a} eligió conservar solo en el equipo las imágenes de algunos volúmenes.`,
	log_event_kept_volumes_released: (a: string): string =>
		`${a} dejó de conservar las imágenes de algunos volúmenes solo en el equipo.`,
	log_event_image_upload_run: (a: string, s: string): string =>
		`Captua hizo una subida a la copia externa (${s}).`,
	log_event_image_upload_refused: (a: string, s: string): string =>
		`Captua no pudo subir un archivo a la copia externa: ${s}.`,
	log_event_image_upload_adopted: (a: string, s: string): string =>
		`Captua asoció con ${s} unos archivos que ya estaban en la copia externa.`,
	log_event_catalogue_backup_verified: (a: string, s: string): string =>
		`Captua verificó la copia externa del catálogo ${s}.`,
	log_event_catalogue_backup_failed: 'Captua no pudo hacer la copia externa del catálogo.',
	log_event_integrity_check: (a: string): string => `${a} hizo una verificación de integridad.`,
	log_event_storage_mount: (a: string, s: string): string => `${a} montó el disco ${s}.`,
	log_event_storage_unmount: (a: string, s: string): string => `${a} desmontó ${s}.`,
	log_event_storage_activated: (a: string, s: string): string =>
		`${a} eligió ${s} para guardar las capturas.`,
	log_event_storage_reset: (a: string): string =>
		`${a} volvió al almacenamiento interno para las capturas.`,
	log_event_network_join: (a: string, s: string): string => `${a} conectó el equipo a la red ${s}.`,
	log_event_network_forget: (a: string, s: string): string => `${a} quitó la red ${s} del equipo.`,
	log_event_power_poweroff: (a: string): string => `${a} apagó el equipo.`,
	log_event_power_reboot: (a: string): string => `${a} reinició el equipo.`,
	log_event_camera_kind_changed: (a: string, s: string): string =>
		`${a} cambió el tipo de cámara a ${s}.`,
	log_event_camera_kind_cleared: (a: string): string =>
		`${a} cambió el tipo de cámara a "Según las cámaras conectadas", así que Captua lo detecta en cada inicio.`,
	log_event_unit_mode_initialised: 'Captua fijó el primer modo del equipo.',
	log_event_unit_mode_changed: (a: string): string => `${a} cambió el modo del equipo.`,
	log_event_unit_mode_resent: (a: string): string =>
		`${a} volvió a enviar a Fisqua el modo del equipo.`,
	log_event_unit_projects_changed: (a: string): string => `${a} cambió la opción "Usar proyectos".`,
	log_event_unit_timezone_changed: (a: string): string => `${a} cambió la zona horaria del equipo.`,
	log_event_unit_default_language_changed: (a: string): string =>
		`${a} cambió el idioma del equipo.`,
	log_event_unit_capture_key_changed: (a: string): string => `${a} cambió la tecla de captura.`,
	log_event_unit_colour_card_shots_changed: (a: string): string =>
		`${a} cambió la opción "Pedir fotos de la tarjeta de color".`,
	log_event_offsite_settings_saved: (a: string): string =>
		`${a} guardó la configuración de la copia externa.`,
	log_event_offsite_settings_refused: 'Captua no guardó la configuración de la copia externa.',
	log_event_testing_space_changed: (a: string): string =>
		`${a} cambió la configuración de pruebas.`,
	log_event_testing_space_cleared: (a: string): string => `${a} vació el espacio de pruebas.`,
	log_event_testing_expired_purged: 'Captua eliminó el material de pruebas cuyo plazo venció.',
	log_event_testing_purge_failed: 'Captua no pudo eliminar el material de pruebas.',
	log_event_testing_purge_file_left: 'Captua no pudo eliminar un archivo de pruebas.',
	log_event_testing_purge_item_failed: 'Captua no pudo eliminar parte del material de pruebas.',
	log_event_testing_purge_root_unreadable:
		'Captua no pudo leer una ubicación con material de pruebas y la dejó para después.',
	log_event_testing_usb_copy_started: (a: string, s: string): string =>
		`${a} empezó a copiar ${s} a una memoria USB.`,
	log_event_testing_usb_copy_ended: (a: string, s: string): string =>
		`Captua terminó de copiar ${s} a una memoria USB.`,
	log_event_login_failed_inactive: (a: string): string =>
		`Intento fallido de iniciar sesión como ${a}: la cuenta está desactivada.`,
	log_event_user_role_changed: (a: string, s: string, from?: string, to?: string): string =>
		from && to ? `${a} cambió el rol de ${s} de ${from} a ${to}.` : `${a} cambió el rol de ${s}.`,
	log_detail_suffix: (detail: string) => ` — ${detail}`,
	log_actor_system: 'sistema',
	config_section_maintenance: 'Mantenimiento',
	config_tmp_files: 'Archivos temporales de previsualización',
	// Fragments around the <code> elements (captua_preview_c*.jpg and /tmp)
	config_tmp_files_desc_p1: 'Elimina los archivos ',
	config_tmp_files_desc_p2: ' de ',
	config_tmp_files_desc_p3: ' que pueden quedar si el servidor se reinicia inesperadamente',
	config_cleaning: 'Limpiando…',
	config_clean_tmp: 'Limpiar /tmp',
	config_tmp_none: 'No había archivos temporales pendientes.',
	config_tmp_deleted: (n: number) =>
		n === 1
			? '1 archivo eliminado correctamente.'
			: `${formatCount(n, 'es')} archivos eliminados correctamente.`,
	config_err_clean: 'Error al limpiar los archivos.',
	config_section_power: 'Energía',
	config_shutdown_label: 'Apagar el equipo',
	config_shutdown_desc:
		'Apaga el equipo de forma segura. Úsalo siempre antes de desconectar la corriente para no dañar la tarjeta de memoria.',
	config_shutdown_btn: 'Apagar',
	config_reboot_label: 'Reiniciar el equipo',
	config_reboot_desc:
		'Reinicia el equipo. La aplicación se recargará automáticamente cuando vuelva a estar disponible.',
	config_reboot_btn: 'Reiniciar',
	config_offline_note:
		'Para capturar y revisar no hace falta conexión a internet. La copia externa y el envío a Fisqua sí la necesitan.',
	config_confirm_reboot_title: '¿Reiniciar el equipo?',
	config_confirm_shutdown_title: '¿Apagar el equipo?',
	config_confirm_reboot_desc:
		'El equipo se reiniciará y la aplicación volverá en un momento. No desconectes la corriente durante el reinicio.',
	config_confirm_shutdown_desc:
		'Espera a que la pantalla se apague antes de desconectar la corriente. Cualquier captura en curso debe terminar primero.',
	config_sending: 'Enviando…',
	config_confirm_reboot_btn: 'Sí, reiniciar',
	config_confirm_shutdown_btn: 'Sí, apagar',
	config_shutting_down: 'Apagando el equipo…',
	config_shutdown_overlay_desc: 'Ya puedes desconectar la corriente cuando la pantalla se apague.',
	config_rebooting: 'Reiniciando el equipo…',
	config_reboot_overlay_desc: 'La aplicación volverá en un momento. No desconectes la corriente.',
	config_err_power_unavailable: 'El control de energía no está disponible en este equipo.',
	config_err_session_expired: 'Tu sesión expiró. Vuelve a iniciar sesión para apagar o reiniciar.',
	config_err_operation: 'No se pudo completar la operación.',

	// ── Users ────────────────────────────────────────────────────────────────
	users_title: 'Gestión de Usuarios',
	users_subtitle: 'Control de acceso y roles del personal',
	users_new: 'Nuevo Usuario',
	users_search_placeholder: 'Buscar usuario…',
	users_filter_role: 'Rol',
	users_status_active: 'Activo',
	users_status_inactive: 'Inactivo',
	users_loading: 'Cargando usuarios…',
	users_err_load: 'Error al cargar usuarios',
	users_empty_filtered: 'Sin resultados para los filtros aplicados',
	users_empty: 'No hay usuarios aún',
	users_col_registered: 'Registrado',
	users_modal_edit_title: 'Editar usuario',
	users_modal_create_title: 'Crear nuevo usuario',
	users_modal_edit_subtitle: 'Modifica los datos del usuario',
	users_modal_create_subtitle: 'Agregar usuario al sistema',
	users_field_username: 'Nombre de usuario',
	users_ph_username: 'Ej: maria.garcia',
	users_ph_email: 'Ej: maria@archivo.org',
	users_ph_password: 'Escribe la contraseña',
	users_ph_confirm: 'Repite la contraseña',
	users_field_account_status: 'Estado de la cuenta',
	users_field_assign_role: 'Asignar rol',
	users_create_btn: 'Crear usuario',
	users_err_create: 'Error al crear usuario',
	users_err_save: 'Error al guardar',
	users_val_username_required: 'El nombre de usuario es obligatorio.',
	users_val_password_required: 'La contraseña es obligatoria.',
	users_val_password_mismatch: 'Las contraseñas no coinciden.',
	users_val_email_format: 'Formato de correo no válido',
	users_delete_title: '¿Eliminar usuario?',
	// Fragment before the <strong>{username}</strong>; " ({email})" follows only
	// when the account has an email address, and the "?" comes last.
	users_delete_confirm_pre: '¿Estás seguro que quieres eliminar a ',
	users_delete_btn: 'Sí, eliminar',
	// Refusals of the edit, create and delete forms (NEH-451), by the backend's code.
	users_err_delete: 'Captua no pudo eliminar al usuario. Intenta de nuevo.',
	users_err_exists: 'Ya existe un usuario con ese nombre de usuario o ese correo.',
	users_err_own_role: 'No puedes cambiar tu propio rol. Otro administrador sí puede.',
	users_err_own_deactivation: 'No puedes desactivar tu propia cuenta. Otro administrador sí puede.',
	users_err_own_deletion: 'No puedes eliminar tu propia cuenta. Otro administrador sí puede.',
	users_err_last_admin:
		'Este es el último administrador activo. Antes de eliminarlo, haz administrador a otro usuario.',
	users_err_testing_account: 'Esta es la cuenta de pruebas. Se cambia en Configuración › Pruebas.',
	users_own_account_note:
		'Esta es tu cuenta. Otro administrador puede cambiarle el rol y el estado.',
	// Set password (NEH-395): an administrator gives another user a new password.
	users_password_action: 'Asignar contraseña',
	users_password_title: (name: string) => `Contraseña nueva para ${name}`,
	users_password_new_label: 'Contraseña nueva',
	users_password_repeat_label: 'Confirmar contraseña nueva',
	users_password_signout_note: 'Al guardar, Captua cierra todas las sesiones de esta persona.',
	users_password_done: (name: string) =>
		`${name} ya tiene una contraseña nueva. Captua cerró todas las sesiones de esta persona.`,
	users_password_err_user_not_found: 'Este usuario ya no existe. Vuelve a cargar la lista.',
	users_password_err_testing_account:
		'Esta es la cuenta de pruebas. Su contraseña se asigna en Configuración › Pruebas.',
	users_password_err_own_account:
		'Esta es tu cuenta. Para cambiar tu contraseña, abre el menú de tu cuenta y elige Cambiar contraseña. Vas a necesitar la contraseña actual.',
	users_password_err_not_permitted:
		'Solo un administrador puede asignarle una contraseña a otra persona.',
	users_password_err_invalid: 'Captua no aceptó esta contraseña. Prueba con otra.',
	users_password_err_generic: 'No se pudo guardar la contraseña. Intenta de nuevo.',
	// Change password (NEH-395): the signed-in user changes their own, from the account menu.
	account_password_action: 'Cambiar contraseña',
	account_password_title: 'Cambiar tu contraseña',
	account_password_current_label: 'Contraseña actual',
	account_password_new_label: 'Contraseña nueva',
	account_password_repeat_label: 'Confirmar contraseña nueva',
	account_password_signout_note:
		'Al guardar, Captua cierra todas tus sesiones, incluida la que estás usando.',
	account_password_val_current_required: 'Escribe tu contraseña actual.',
	account_password_done_title: 'Ya tienes una contraseña nueva',
	account_password_done:
		'Captua cerró todas tus sesiones. Vuelve a iniciar sesión con la contraseña nueva.',
	account_password_err_wrong_current: 'La contraseña actual no es correcta.',
	account_password_err_testing_account:
		'La contraseña de la cuenta de pruebas la asigna un administrador, en Configuración › Pruebas.',
	account_password_err_invalid: 'Captua no aceptó esta contraseña. Prueba con otra.',
	account_password_err_generic: 'No se pudo cambiar tu contraseña. Intenta de nuevo.',

	// ── Projects (list) ──────────────────────────────────────────────────────
	proj_title: 'Gestión de Proyectos',
	proj_subtitle: 'Fondos, series, secciones',
	proj_new: 'Nuevo proyecto',
	proj_search_placeholder: 'Buscar por nombre, código…',
	proj_loading: 'Cargando proyectos…',
	proj_empty_search: 'Sin resultados para tu búsqueda',
	proj_empty: 'No hay proyectos aún',
	proj_create_first: 'Crear primer proyecto',
	proj_col_project: 'Proyecto',
	proj_col_reference: 'Referencia',
	proj_col_start_date: 'Fecha Inicio',
	proj_modal_edit_title: 'Editar Proyecto',
	proj_field_name: 'NOMBRE DEL PROYECTO',
	proj_ph_name: 'Ej: Fondo Colonial 2024',
	proj_field_description: 'DESCRIPCIÓN',
	proj_ph_description: 'Breve descripción del contenido',
	proj_field_fonds: 'FONDO',
	proj_ph_fonds: 'Ej: Archivo Anexo: Grupo I',
	proj_field_series: 'SERIE / SECCIÓN',
	proj_ph_series: 'Ej: Aduanas',
	proj_field_refcode: 'SIGNATURA ARCHIVÍSTICA',
	proj_ph_refcode: 'Ej: CO.AGN.SAA-I.1.1.1',
	proj_create_btn: 'Crear proyecto',
	proj_err_create: (msg: string) => `No se pudo crear el proyecto: ${msg}`,
	proj_err_delete: (msg: string) => `No se pudo eliminar el proyecto: ${msg}`,
	// The sentence after proj_err_delete's colon, for each coded refusal of a delete.
	// A part whose count is 0 is left out; the caller never passes 0 for both.
	proj_err_delete_not_empty: (collections: number, records: number) => {
		const volumes = collections === 1 ? '1 volumen' : `${formatCount(collections, 'es')} volúmenes`;
		const recs = records === 1 ? '1 registro' : `${formatCount(records, 'es')} registros`;
		if (collections > 0 && records > 0)
			return `todavía tiene ${volumes} y ${recs}. Muévelos o elimínalos primero.`;
		const count = collections > 0 ? collections : records;
		return `todavía tiene ${collections > 0 ? volumes : recs}. ${count === 1 ? 'Muévelo o elimínalo primero.' : 'Muévelos o elimínalos primero.'}`;
	},
	proj_err_delete_files_held:
		'Captua todavía guarda en este proyecto archivos que pertenecen a otros registros. Mueve primero esos registros.',
	proj_err_delete_manifest_foreign:
		'en su carpeta hay un manifiesto de captura que no es de este proyecto. Sácalo primero de esa carpeta.',
	proj_delete_title: 'Eliminar proyecto',
	proj_checking_contents: 'Verificando contenido…',
	proj_not_empty: 'Este proyecto no está vacío',
	proj_contains_pre: 'Contiene ',
	proj_collections_count: (n: number) =>
		n === 1 ? '1 volumen' : `${formatCount(n, 'es')} volúmenes`,
	proj_contains_mid: ' con ',
	proj_images_count: (n: number) => (n === 1 ? '1 imagen' : `${formatCount(n, 'es')} imágenes`),
	proj_delete_warning:
		'Si lo eliminas sin mover, todo el contenido se perderá de forma permanente.',
	proj_move_label: 'MOVER VOLÚMENES A OTRO PROYECTO (OPCIONAL)',
	proj_move_none: '— Eliminar sin mover —',
	proj_move_hint: (n: number) =>
		n === 1
			? 'El volumen se moverá antes de eliminar el proyecto.'
			: `Los ${formatCount(n, 'es')} volúmenes se moverán antes de eliminar el proyecto.`,
	proj_delete_confirm_pre: '¿Estás seguro de que deseas eliminar ',
	proj_deleting_moving: 'Moviendo y eliminando…',
	proj_move_and_delete: 'Mover y eliminar',
	proj_delete_without_moving: 'Eliminar sin mover',

	// ── Project detail (volumes) ───────────────────────────────────
	pd_subtitle: 'Gestión de volúmenes del proyecto',
	pd_new_collection: 'Nuevo volumen',
	pd_back: 'Volver a Proyectos',
	pd_kpi_total_records: 'Total registros',
	pd_members: 'Colaboradores',
	pd_loading: 'Cargando volúmenes…',
	pd_empty_search: 'Sin resultados',
	pd_empty: 'No hay volúmenes aún',
	pd_create_first: 'Crear primer volumen',
	pd_col_collection: 'Volumen',
	pd_col_records: 'Núm. Registros',
	pd_col_date: 'Fecha',
	pd_status_active: 'Activa',
	pd_status_completed: 'Completada',
	pd_modal_edit_title: 'Editar volumen',
	pd_modal_create_title: 'Nuevo volumen',
	pd_modal_project: (name: string) => `Proyecto: ${name}`,
	pd_field_title: 'TÍTULO',
	pd_ph_title: 'Ej: Misiones Religiosas',
	pd_field_refcode: 'SIGNATURA',
	pd_ph_refcode: 'Ej: CO.AGN.SAA-I.1.1.2',
	pd_field_creator: 'NOMBRE DEL CREADOR',
	pd_ph_creator: 'Persona o institución que creó los documentos',
	pd_field_dates: 'FECHAS DE CREACIÓN',
	pd_date_from: 'DESDE',
	pd_date_to: 'HASTA (opcional)',
	pd_ph_date_from: 'Ej: 1987, 1987-04 o 1987-04-15',
	pd_ph_date_to: 'Ej: 1990, 1990-12 o 1990-12-31',
	pd_field_notes: 'NOTAS / DESCRIPCIÓN',
	pd_ph_notes: 'Descripción breve u observaciones…',
	pd_create_btn: 'Crear volumen',
	pd_val_start_date:
		'Fecha de inicio inválida. Acepta año (AAAA), año-mes (AAAA-MM) o fecha completa (AAAA-MM-DD).',
	pd_val_end_date:
		'Fecha de fin inválida. Acepta año (AAAA), año-mes (AAAA-MM) o fecha completa (AAAA-MM-DD).',
	pd_val_date_range: 'La fecha de fin no puede ser anterior a la fecha de inicio.',
	pd_err_create_collection: 'No se pudo guardar el volumen. Intenta de nuevo.',
	pd_err_delete_collection: 'No se pudo eliminar el volumen. Intenta de nuevo.',
	pd_err_delete_has_subvolumes:
		'Este volumen no se puede eliminar porque todavía contiene otros volúmenes.',
	pd_err_move_under_review: (n: number) =>
		n === 1
			? 'Un registro de este volumen está en revisión, así que no se puede mover. Primero retira el volumen con "Retirar de revisión".'
			: `Hay ${formatCount(n, 'es')} registros de este volumen en revisión, así que no se pueden mover. Primero retira el volumen con "Retirar de revisión".`,
	pd_err_delete_not_empty:
		'Este volumen todavía tiene registros. Muévelos a otro volumen antes de eliminarlo.',
	// A records move between a volume Captua keeps on the unit and one it does not (NEH-320).
	pd_err_move_kept_line:
		'Captua guarda solo en este equipo uno de los dos volúmenes y el otro no, así que no puede mover los registros de uno al otro. Elige un volumen de destino que Captua guarde igual que este, o incluye primero en el modo actual el que Captua guarda solo en este equipo.',
	// Refusals of a file change while another process reads the files
	// (volume-refusals.ts).
	vol_err_volume_busy:
		'En el momento en que pediste el cambio, se estaban agregando o quitando registros en este volumen, así que Captua no cambió nada. Intenta de nuevo en un momento.',
	vol_err_files_being_read:
		'Captua está preparando un archivo de este volumen para la copia externa. Intenta de nuevo en un momento.',
	vol_err_files_being_read_project:
		'Captua está preparando un archivo de un volumen de este proyecto para la copia externa. Intenta de nuevo en un momento.',
	vol_err_export_running:
		'Captua está exportando este volumen. Espera a que termine la exportación y vuelve a intentarlo.',
	vol_err_export_in_subtree:
		'Captua está exportando este volumen o uno de los volúmenes que contiene. Espera a que termine la exportación y vuelve a intentarlo.',
	vol_err_export_in_project:
		'Captua está exportando un volumen de este proyecto. Espera a que termine la exportación y vuelve a intentarlo.',
	vol_err_files_changing:
		'Captua está moviendo, renombrando o eliminando archivos de este volumen. Vuelve a intentar la exportación en un momento.',
	vol_err_stored_offsite: (n: number): string =>
		n === 1
			? 'Un registro tiene archivos que ya están guardados en la copia externa como parte de este volumen, así que no se puede mover a otro volumen.'
			: `Hay ${formatCount(n, 'es')} registros con archivos que ya están guardados en la copia externa como parte de este volumen, así que no se pueden mover a otro volumen.`,
	pd_member_implicit: 'Acceso implícito (no se puede eliminar)',
	pd_member_remove: 'Eliminar colaborador',
	pd_member_add: 'Añadir colaborador',
	pd_member_select: '— Elige un usuario —',
	pd_member_adding: 'Añadiendo…',
	pd_member_add_btn: 'Añadir',
	pd_err_member_add: 'Error al añadir colaborador',
	pd_err_member_remove: 'Error al eliminar colaborador',
	pd_delete_collection_title: 'Eliminar volumen',
	pd_delete_loading: 'Cargando información…',
	pd_col_not_empty: 'Este volumen no está vacío',
	pd_records_count: (n: number) => (n === 1 ? '1 registro' : `${formatCount(n, 'es')} registros`),
	pd_delete_warning: 'Para eliminarlo, primero muévelos a otro volumen.',
	pd_move_label: 'MOVER LOS REGISTROS A',
	pd_move_none: '— Elige un volumen —',
	pd_move_hint_none: 'Elige un volumen de destino para poder eliminar este.',
	pd_move_hint_selected:
		'Los registros se moverán al volumen seleccionado antes de eliminar este volumen.',
	pd_delete_confirm_pre: '¿Estás seguro de que quieres eliminar el volumen ',
	pd_field_stem: 'RAÍZ',
	pd_ph_stem: 'Ej: co-ahrb-aht-003',
	pd_stem_help:
		'El nombre de cada archivo de este volumen empieza con la raíz. Por lo general, es el código de referencia del volumen en Fisqua. No se puede cambiar después de capturar imágenes.',
	pd_stem_locked:
		'Ya se capturaron imágenes de este volumen con esta raíz, así que ya no se puede cambiar.',
	pd_val_stem_required: 'La raíz es obligatoria.',
	pd_val_stem_too_long: (max: number) => `La raíz no puede tener más de ${max} caracteres.`,
	pd_val_stem_pattern:
		'Usa solo minúsculas sin tildes ni eñe (a–z) y números. Puedes separar partes con un guion, pero sin dos guiones seguidos ni guion al comienzo o al final.',
	pd_err_stem_differs_from_reference_code: (externalId: string, stem: string): string =>
		`La raíz tiene que coincidir con el código de referencia del volumen en Fisqua: usa "${externalId}" en lugar de "${stem}".`,
	pd_err_stem_taken: 'Otro volumen ya usa esta raíz.',
	pd_err_stem_fixed:
		'Ya se capturaron imágenes de este volumen, así que ya no se puede cambiar la raíz.',
	pd_no_stem_badge: 'Sin raíz',
	pd_no_stem_title: 'Este volumen no tiene raíz. Asígnale una antes de capturar.',
	pd_delete_stem_reserved:
		'Este volumen no se puede eliminar porque tiene raíz y ya tiene imágenes capturadas. Captua lo conserva para que esa raíz nunca se le asigne a otro volumen.',

	// ── Volume workspace (review) ──────────────────────────────────
	col_back_to_project: 'Volver al proyecto',
	col_breadcrumb_nav: 'Navegación',
	col_open_in_camera: 'Abrir la pantalla de captura para este volumen',
	col_live_preview: 'Capturar',
	col_current_user: 'Usuario actual',
	col_loading_images: 'Cargando imágenes…',
	status_captured_plural: 'Capturados',
	status_rejected_plural: 'Rechazados',
	status_approved_plural: 'Aprobados',
	col_no_records: 'Sin registros',
	col_approve: 'Aprobar',
	col_reject: 'Rechazar',
	col_mark_error_btn: 'Marcar error',
	col_add_note: 'Agregar nota',
	col_reason_done: 'Listo',
	col_reject_error: 'No se pudo rechazar el registro. Intenta de nuevo.',
	col_reject_needs_reason: 'Debes seleccionar al menos un error.',
	col_reject_other_needs_note:
		'Para rechazar por "Otro" hace falta una nota. Usa "Agregar nota" para describir el problema.',
	col_reject_comment_too_long: (max: number): string =>
		`No se pudo rechazar el registro: Fisqua guarda notas de hasta ${formatCount(max, 'es')} caracteres. Acorta la nota y vuelve a intentarlo.`,
	col_annotation_note_count: (n: number, max: number): string =>
		`${formatCount(n, 'es')} de ${formatCount(max, 'es')} caracteres`,
	col_reject_other_note_error:
		'No se pudo rechazar el registro: si eliges "Otro", debes agregar una nota que describa el problema.',
	col_review_approve_error: 'No se pudo aprobar el registro. Intenta de nuevo.',
	// ── Send for review (NEH-260) ───────────────────────────────────
	col_handover_send: 'Enviar a revisión',
	col_handover_send_new: (n: number) =>
		n === 1 ? 'Enviar 1 registro nuevo' : `Enviar ${formatCount(n, 'es')} registros nuevos`,
	col_handover_take_back: 'Retirar de revisión',
	col_handover_confirm_title: '¿Enviar el volumen a revisión?',
	col_handover_confirm_body: (n: number) =>
		n === 1
			? 'El registro capturado quedará en revisión. Mientras lo esté, no podrás moverlo a otro volumen.'
			: `Los ${formatCount(n, 'es')} registros capturados quedarán en revisión. Mientras lo estén, no podrás moverlos a otro volumen.`,
	col_handover_confirm_undo: (n: number): string =>
		n === 1
			? 'Si te equivocas, puedes retirarlo con "Retirar de revisión".'
			: 'Si te equivocas, puedes retirarlos con "Retirar de revisión".',
	col_handover_confirm_submit: 'Enviar',
	col_handover_refused_title: 'No se pudo enviar el volumen',
	col_handover_refused_body: (n: number) =>
		n === 1
			? 'Hay un registro que todavía no se puede enviar porque le falta la imagen o la que tiene fue rechazada. Vuelve a capturar su imagen y envía el volumen de nuevo.'
			: `Hay ${formatCount(n, 'es')} registros que todavía no se pueden enviar porque les falta la imagen o la que tienen fue rechazada. Vuelve a capturar sus imágenes y envía el volumen de nuevo.`,
	col_handover_refused_unchanged: 'No se cambió el estado de ningún registro.',
	col_handover_sent: (n: number) =>
		n === 1
			? 'Se envió 1 registro a revisión.'
			: `Se enviaron ${formatCount(n, 'es')} registros a revisión.`,
	col_handover_nothing_to_send: 'No había registros capturados para enviar.',
	col_handover_send_error: 'No se pudo enviar el volumen a revisión. Intenta de nuevo.',
	col_takeback_confirm_title: '¿Retirar el volumen de revisión?',
	col_takeback_confirm_body: (n: number) =>
		n === 1
			? 'El registro en revisión quedará otra vez en estado Capturado y podrás seguir trabajando en él.'
			: `Los ${formatCount(n, 'es')} registros en revisión quedarán otra vez en estado Capturado y podrás seguir trabajando en ellos.`,
	// Approved (a) and rejected (r) records that taking the volume back leaves
	// alone. The component does not call this when a = r = 0.
	col_takeback_confirm_kept: (a: number, r: number) => {
		if (a > 0 && r > 0) {
			const ap =
				a === 1 ? 'El registro aprobado' : `Los ${formatCount(a, 'es')} registros aprobados`;
			const rp = r === 1 ? 'el rechazado' : `los ${formatCount(r, 'es')} rechazados`;
			return `${ap} y ${rp} se quedan como están, porque ya se revisaron.`;
		}
		const n = a > 0 ? a : r;
		const word = a > 0 ? 'aprobado' : 'rechazado';
		return n === 1
			? `El registro ${word} se queda como está, porque ya se revisó.`
			: `Los ${formatCount(n, 'es')} registros ${word}s se quedan como están, porque ya se revisaron.`;
	},
	col_takeback_confirm_submit: 'Retirar',
	col_takeback_done: (n: number) =>
		n === 1
			? 'Se retiró 1 registro de revisión.'
			: `Se retiraron ${formatCount(n, 'es')} registros de revisión.`,
	col_takeback_nothing: 'No había registros en revisión para retirar.',
	col_takeback_error: 'No se pudo retirar el volumen de revisión. Intenta de nuevo.',
	col_review_not_sent_hint:
		'Este registro no está en revisión. Podrás aprobarlo o rechazarlo cuando se envíe a revisión.',
	// Only after a send or take-back that succeeded.
	col_records_reload_error:
		'El cambio se guardó, pero no se pudo actualizar la lista de registros. Recarga la página para ver el estado actual de los registros.',
	col_recapture_btn: 'Recapturar imagen',
	col_annotation_comment_placeholder: 'Agrega un comentario (opcional)…',
	col_annotation_note_required_placeholder: 'Describe el problema (obligatorio para "Otro")…',
	col_review_confirm_approve: '¿Confirmas que quieres aprobar esta imagen?',
	col_review_confirm_reject: '¿Confirmas que quieres rechazar esta imagen?',
	col_review_confirm_undo_approve: '¿Confirmas que quieres deshacer la aprobación de esta imagen?',
	col_review_confirm_undo_reject: '¿Confirmas que quieres deshacer el rechazo de esta imagen?',
	col_pending_recapture: 'Pendiente de recaptura',
	col_approved_badge: 'Aprobada',
	col_renumber: 'Renumerar',
	col_reorder_done: 'Listo',
	col_reorder: 'Reordenar',
	col_thumb_size: 'Tamaño de las miniaturas',
	col_columns_aria: 'Número de columnas',
	col_filter_by_status: 'Filtrar por estado:',
	col_clear_filter: '× Limpiar',
	col_filters_disabled_reorder:
		'Los filtros se desactivan durante el reordenamiento para no alterar la secuencia',
	col_image_n: (i: number) => `Imagen ${i}`,
	col_renumber_modal_title: '¿Renumerar los registros?',
	col_renumber_desc:
		'Captua numerará los registros de este volumen a partir de 1, en el orden en que aparecen ahora, sin cambiar el nombre de ningún archivo.',
	col_renumbering: 'Renumerando…',
	col_renumber_error: 'Captua no pudo renumerar los registros de este volumen. Intenta de nuevo.',
	col_renumber_done: (n: number) =>
		n === 0
			? 'Este volumen no tiene registros para renumerar.'
			: n === 1
				? 'Se renumeró 1 registro.'
				: `Se renumeraron ${formatCount(n, 'es')} registros.`,
	col_reorder_stale:
		'Mientras reordenabas, se agregaron o se quitaron registros en este volumen, así que Captua no guardó el orden nuevo. Captua volvió a cargar el orden guardado.',
	col_reorder_error:
		'Captua no pudo guardar el orden nuevo. Captua volvió a cargar el orden guardado.',
	col_delete_record_error_title: 'No se pudo eliminar el registro',
	col_delete_record_retry: 'Intenta de nuevo en un momento.',
	col_prev: 'Anterior',
	col_next: 'Siguiente',
	col_left_page_short: 'Cámara derecha · par/verso',
	col_right_page_short: 'Cámara izquierda · impar/recto',
	col_left_page: 'Página par/verso',
	col_right_page: 'Página impar/recto',
	col_image_alt: (id: number | string) => `Imagen ${id}`,
	col_record_locked: (statusLabel: string) => `Registro bloqueado (${statusLabel})`,
	col_status_in_review_lc: 'en revisión',
	col_status_approved_lc: 'aprobado',
	col_retake: 'Volver a capturar',
	col_retake_confirm:
		'¿Volver a capturar este registro desde la pantalla de captura? Captua guardará las imágenes actuales como versiones anteriores.',
	col_delete_record_confirm: '¿Eliminar permanentemente este registro y todas sus imágenes?',
	// A picture of a page names the camera and the page. Role `right` is the
	// odd/recto page, photographed by the left camera; role `left` is the
	// even/verso page, photographed by the right camera.
	cam_page_odd: 'Cámara izquierda · impar/recto',
	cam_page_even: 'Cámara derecha · par/verso',
	page_term_odd: 'impar/recto',
	page_term_even: 'par/verso',
	badge_cam_left: 'I',
	badge_cam_right: 'D',
	col_err_blurry: 'Imagen movida',
	col_err_glare: 'Reflejo/Brillo',
	col_err_shadows: 'Sombras',
	col_err_focus: 'Fuera de foco',
	col_err_exposure: 'Exposición',
	col_err_debris: 'Impurezas en superficie',
	col_err_framing: 'Encuadre',
	col_err_obstruction: 'Obstrucción',
	col_err_other: 'Otro',
	// One line beneath each reason in "Mark error", saying what it covers.
	col_err_blurry_gloss:
		'La cámara o la página se movió durante la captura y los trazos se ven arrastrados.',
	col_err_glare_gloss: 'La luz rebota en la página y no deja ver una parte.',
	col_err_shadows_gloss: 'Una sombra cae sobre la página y oscurece o tapa una parte.',
	col_err_focus_gloss:
		'La cámara enfocó por delante o por detrás de la página y por eso el texto no se ve nítido.',
	col_err_exposure_gloss: 'Toda la imagen está tan oscura o tan clara que no se puede leer.',
	col_err_debris_gloss:
		'En la imagen se ve polvo, un pelo o suciedad que había en la página o delante del lente.',
	col_err_framing_gloss:
		'Una parte de la página está por fuera del cuadro o la página está mal ubicada dentro del cuadro.',
	col_err_obstruction_gloss: 'Un dedo, una pesa u otro objeto tapa parte de la página.',
	col_err_other_gloss: 'Cualquier otro problema. Descríbelo en la nota.',
	col_tab_info: 'Información de la imagen',
	col_tab_edit: 'Controles de previsualización',
	col_tab_comments: 'Anotaciones',
	col_no_images: 'Sin imágenes',
	col_info_format: 'Formato',
	col_info_dimensions: 'Dimensiones',
	col_info_size: 'Tamaño',
	col_info_sequence: 'Secuencia',
	col_info_file: 'Archivo',
	col_info_captured: 'Capturada',
	col_select_record: 'Selecciona un registro',
	col_rotate: 'Girar',
	col_rotate_left: 'Izquierda',
	col_rotate_right: 'Derecha',
	col_slider_reset: 'Volver a cero',
	col_brightness: 'Brillo',
	col_contrast: 'Contraste',
	col_saturation: 'Saturación',
	col_no_annotations: 'Sin anotaciones — agrega una nota o marca un error',
	col_delete_annotation: 'Eliminar anotación',
	col_annotation_load_error: 'No se pudieron cargar las anotaciones. Intenta de nuevo.',
	col_annotation_save_error: 'No se pudo guardar la anotación. Intenta de nuevo.',
	col_annotation_delete_error: 'No se pudo eliminar la anotación. Intenta de nuevo.',
	col_role_left: 'Imagen de la página par/verso',
	col_role_right: 'Imagen de la página impar/recto',
	col_role_overview: 'Vista general',
	col_empty_collection: 'Sin imágenes en este volumen',
	col_col_title: 'Título',
	col_col_images: 'Imágenes',
	col_col_captures: 'Capturas',
	col_view_list: 'Vista lista',
	col_view_spread: 'Vista libro',
	col_view_spread_aria: 'Vista libro abierto',
	col_view_grid: 'Vista cuadrícula',
	col_zoom_in: 'Acercar',
	col_zoom_out: 'Alejar',
	col_fit_screen: 'Ajustar pantalla',
	col_fit_screen_aria: 'Ajustar a pantalla',
	col_zoom_actual: 'Tamaño real (1:1)',
	col_zoom_actual_aria: 'Tamaño real (1:1)',
	col_export_available: 'Exportar BagIt (todos aprobados)',
	col_export_unavailable: 'Exportar BagIt (requiere todos aprobados)',
	col_export: 'Exportar BagIt',
	col_err_export: 'Error al exportar',
	col_export_generating: 'Generando BagIt…',
	// "Checksum" stays: it is the term BagIt and archival preservation use,
	// and the rest of this catalogue uses it.
	col_export_copying: 'Copiando imágenes y calculando checksums',
	col_export_done: 'Exportación completada',
	col_download_zip: 'Descargar ZIP',
	col_download_image: 'Descargar imagen',
	// NEH-139: RAW images in the inspection viewers
	raw_preview_badge: 'Vista previa (RAW)',
	raw_preview_hint:
		'El navegador no puede mostrar archivos RAW. Esta es la vista previa JPEG guardada junto al original.',
	raw_thumbnail_badge: 'Miniatura (RAW)',
	raw_thumbnail_hint:
		'El navegador no puede mostrar archivos RAW, y este archivo no tiene vista previa en tamaño completo. Esta es su miniatura, en baja resolución.',
	raw_unviewable_title: 'No se puede mostrar este formato',
	raw_unviewable_body:
		'El navegador no puede mostrar archivos RAW, y este archivo no tiene vista previa.',
	image_original_stored: 'El archivo original está guardado en el equipo.',
	image_file_missing: 'No se encontró el archivo de esta imagen.',
	// NEH-139: non-RAW images the browser cannot display (TIFF) or that fail to load
	image_thumbnail_badge: 'Miniatura',
	image_thumbnail_hint_format: (ext: string) =>
		`El navegador no puede mostrar archivos ${ext}. Esta es la miniatura de este archivo, en baja resolución.`,
	image_thumbnail_hint:
		'No se pudo mostrar este archivo en tamaño completo. Esta es su miniatura, en baja resolución.',
	image_unviewable_title: 'No se puede mostrar esta imagen',
	image_unviewable_body_format: (ext: string) =>
		`El navegador no puede mostrar archivos ${ext}, y la miniatura de este archivo tampoco se pudo mostrar.`,
	image_unviewable_body: 'No se pudo mostrar este archivo ni su miniatura.',
	// NEH-248: an image freed from the card (RecordImageDisplay.svelte)
	freed_title: 'Imagen guardada en la copia externa',
	freed_where:
		'Este archivo está guardado fuera del equipo, en la copia externa, para liberar espacio en la tarjeta de memoria.',
	freed_nothing_lost:
		'No se perdió nada: Captua verificó la copia externa antes de quitar el archivo de la tarjeta.',
	freed_restore_hint:
		'Si necesitas verlo en tamaño completo, un administrador puede restaurar el volumen en la tarjeta.',
	// NEH-380: instead of freed_restore_hint on a unit that cannot restore (`restorable` false).
	freed_no_restore_hint:
		'Este equipo no puede leer la copia externa, así que la imagen en tamaño completo no se puede ver aquí.',
	// NEH-380: the export, or the image ZIP, of a volume with freed files on a unit that cannot restore.
	export_freed_no_restore:
		'Las imágenes de este volumen están solo en la copia externa, que este equipo no puede leer. Por eso, el volumen no se puede exportar desde aquí.',
	freed_thumbnail_note: 'Lo que ves es la miniatura, que Captua conserva en el equipo.',
	col_export_blocked_title: 'Aún no se puede exportar',
	col_export_blocked_desc:
		'Todos los registros deben estar aprobados antes de exportar. Los siguientes aún no lo están:',
	col_download_choose_title: 'Exportar o descargar',
	col_download_choose_desc: 'Elige qué quieres obtener de este volumen',
	col_bagit_option_title: 'Paquete de archivo (BagIt)',
	col_bagit_option_desc: 'Versión final certificada: imágenes, checksums y manifiesto.',
	col_bagit_requires_approval: 'Requiere todos aprobados',
	col_images_option_title: 'Imágenes (ZIP)',
	col_images_option_desc: 'Solo los archivos de imagen, sin metadatos de preservación.',
	col_images_always: 'Disponible en cualquier momento',
	col_zip_generating: 'Preparando ZIP de imágenes…',
	col_zip_error: 'No se pudo generar el ZIP',
	col_zip_freed:
		'Algunas imágenes de este volumen están guardadas en la copia externa y ya no están en la tarjeta, así que no se pueden incluir en el ZIP. Un administrador puede restaurar el volumen desde "Espacio en la tarjeta".',
	col_export_freed: (n: number): string =>
		`${n === 1 ? 'Un archivo de este volumen está guardado en la copia externa y ya no está' : `${formatCount(n, 'es')} archivos de este volumen están guardados en la copia externa y ya no están`} en la tarjeta, así que Captua no puede armar el paquete. Para exportar el volumen, primero un administrador debe restaurarlo desde "Espacio en la tarjeta", junto a la línea de la copia externa.`,
	// ── Capture manifest for Fisqua ─────────────────────────────────────────
	col_manifest_option_title: 'Manifiesto de captura (Fisqua)',
	col_manifest_option_desc:
		'Un archivo JSON que le indica a Fisqua qué páginas de este volumen están en la copia externa.',
	col_manifest_requires: 'Requiere envío a revisión y copia externa completa',
	col_manifest_preparing: 'Preparando el manifiesto de captura…',
	col_manifest_refused_title: 'Todavía no se puede exportar el manifiesto de captura',
	col_manifest_refused_body:
		'Fisqua rechazaría este archivo. Corrige lo siguiente y vuelve a exportarlo.',
	col_manifest_records: (ids: number[]): string => {
		const shown = ids.slice(0, 20).join(', ');
		const rest = ids.length - 20;
		return `${ids.length === 1 ? 'Registro' : 'Registros'} ${shown}${rest > 0 ? ` y ${formatCount(rest, 'es')} más` : ''}`;
	},
	col_manifest_rule_tenant_missing:
		'Este equipo no tiene configurada la carpeta de su institución en la copia externa, así que el manifiesto no puede indicar dónde está el volumen. Avisa al administrador: tiene que definir CAPTUA_OFFSITE_TENANT y reiniciar Captua.',
	col_manifest_rule_tenant_invalid:
		'La carpeta de la institución configurada en este equipo para la copia externa no es válida. Avisa al administrador: tiene que corregir CAPTUA_OFFSITE_TENANT y reiniciar Captua.',
	col_manifest_rule_no_stem:
		'El volumen no tiene raíz, así que sus imágenes no tienen nombres que Fisqua pueda leer. Asígnale una raíz al volumen: su código de referencia en Fisqua.',
	col_manifest_rule_no_project:
		'El volumen no pertenece a ningún proyecto, y el manifiesto tiene que indicar a cuál pertenece. Mueve el volumen a un proyecto.',
	col_manifest_rule_records_captured:
		'Algunos registros siguen en estado Capturado, así que el volumen todavía no está en revisión. Envíalo a revisión cuando termines de capturarlo.',
	col_manifest_rule_sequence_missing:
		'Algunos registros no tienen número de secuencia. Renumera el volumen.',
	col_manifest_rule_sequence_repeated:
		'Algunos registros tienen el mismo número de secuencia. Renumera el volumen.',
	col_manifest_rule_roles_invalid:
		'Algunos registros no tienen una imagen única, ni tampoco una imagen de la página par/verso, una de la impar/recto o las dos. Vuelve a capturarlos para que cada uno tenga una imagen única o dos imágenes: una de la página par/verso y otra de la impar/recto.',
	col_manifest_rule_capture_id_missing:
		'Algunas imágenes no tienen identificador de captura, así que el manifiesto de captura no tiene el checksum de esas imágenes. Vuelve a capturar esos registros.',
	col_manifest_rule_not_uploaded:
		'Algunas imágenes todavía no están verificadas en la copia externa. Espera a que Captua termine de copiarlas y verificarlas, y vuelve a exportar.',
	col_manifest_rule_preview_not_uploaded:
		'Las vistas previas de algunas imágenes RAW todavía no están verificadas en la copia externa. Espera a que Captua termine de copiarlas y verificarlas, y vuelve a exportar.',
	col_manifest_rule_raw_without_preview:
		'Algunas imágenes RAW no tienen vista previa, ni en la copia externa ni en la tarjeta. Fisqua no puede leer un archivo RAW, así que hay que volver a capturar esos registros.',
	col_manifest_rule_upload_refused:
		'Captua no pudo subir algunos archivos a la copia externa: aparecen como "requieren atención" en la línea de la copia externa del volumen. Resuélvelos y vuelve a exportar.',
	col_manifest_rule_key_outside:
		'Algunos archivos están guardados en la copia externa fuera de las carpetas de este volumen. Captua nunca cambia el nombre de un archivo en la copia externa, así que hay que volver a capturar esos registros.',
	col_manifest_rule_filename_form:
		'Algunas imágenes están guardadas en la copia externa con nombres que no corresponden a los nombres de archivo de este volumen. Captua nunca cambia el nombre de un archivo en la copia externa, así que hay que volver a capturar esos registros.',
	col_manifest_rule_page_key_repeated:
		'Hay más de una imagen guardada con el mismo nombre, y Fisqua usa ese nombre para identificar cada página. Hay que volver a capturar los registros de esas imágenes.',
	col_manifest_rule_sha256_missing:
		'El manifiesto de captura no tiene un checksum SHA-256 válido para algunas imágenes. Avisa al administrador: tiene que ejecutar en el equipo la verificación de integridad del volumen y resolver lo que encuentre.',
	col_manifest_rule_preview_sha256_missing:
		'Las vistas previas de algunas imágenes RAW no tienen checksum SHA-256 registrado, porque esas imágenes se capturaron antes de que Captua empezara a registrarlo. Avisa al administrador: tiene que ejecutar backfill-preview-digests para este volumen en el equipo. Después, vuelve a exportar.',
	col_manifest_rule_no_pages:
		'Ningún registro en revisión o aprobado tiene imágenes, así que Fisqua no tiene páginas que registrar. Envía a revisión registros con imágenes.',
	col_manifest_rule_reference_code_differs:
		'El código de referencia del volumen en Fisqua no coincide con la raíz del volumen, así que Captua no lo envía a Fisqua. Desde aquí no se puede cambiar el código de referencia. Avisa al administrador: tiene que hacer coincidir el código de referencia con la raíz. Después, retira el volumen con "Retirar de revisión" y vuelve a enviarlo a revisión.',
	col_manifest_rule_other: 'Fisqua rechazaría el archivo por otro motivo.',
	col_manifest_err_title: 'No se pudo descargar el manifiesto de captura',
	col_manifest_err_not_found:
		'Captua no encontró este volumen. Vuelve al proyecto y ábrelo de nuevo.',
	col_manifest_err: 'Captua no pudo preparar el manifiesto de captura. Intenta de nuevo.',
	bug_report_button: 'Reportar un problema',
	bug_report_title: 'Reportar un problema',
	bug_report_desc: 'Cuéntanos qué pasó. Se abrirá GitHub con un reporte prellenado.',
	bug_field_what: '¿Qué pasó?',
	bug_field_what_ph: 'Describe el problema (mínimo 10 caracteres)',
	bug_field_expected: '¿Qué esperabas que pasara?',
	bug_field_steps: 'Pasos para reproducirlo',
	bug_field_optional: 'Opcional',
	bug_attach_title: 'Qué vamos a adjuntar',
	bug_attach_context: 'Información del entorno (ruta, versión, navegador, etc.)',
	bug_attach_errors: 'Errores recientes (con datos sensibles ocultos)',
	bug_min_chars: 'Escribe al menos 10 caracteres.',
	bug_submit: 'Abrir reporte en GitHub',
	bug_crash_title: 'Algo salió mal',
	bug_crash_desc: 'Puedes reportar este problema para que lo revisemos.',
	bug_report_this: 'Reportar este problema',

	// ── First-time setup ─────────────────────────────────────────────────────
	setup_title: 'Configuración inicial',
	setup_subtitle: 'Crea la cuenta del administrador.',
	setup_ph_username: 'ej. admin',
	setup_ph_email: 'admin@ejemplo.com',
	setup_ph_password: 'Al menos 8 caracteres',
	setup_ph_confirm: 'Repite la contraseña',
	setup_submit: 'Crear cuenta de administrador',
	setup_submit_loading: 'CREANDO CUENTA',
	setup_creating: 'Creando la cuenta…',
	setup_step: (n: number, total: number) => `Paso ${n} de ${total}`,
	setup_change_language: 'Cambiar el idioma',
	setup_not_local:
		'La configuración inicial está pensada para hacerse en la pantalla del propio equipo. Para hacerla desde otro dispositivo, necesitas el token de arranque.',
	setup_err_signin:
		'La cuenta quedó creada, pero Captua no pudo iniciar tu sesión. Hazlo tú desde la página de inicio de sesión.',
	setup_no_answer:
		'Captua no recibió respuesta del equipo, así que no sabe si la cuenta quedó creada.',
	setup_check_account: 'Comprobar si la cuenta quedó creada',
	setup_check_failed: 'Captua no pudo hacer la comprobación. Intenta de nuevo.',
	setup_other_account:
		'Este equipo ya tiene una cuenta, pero no es la que escribiste. Pídele a quien la creó que te agregue como usuario.',
	setup_go_to_login: 'Ir a la página de inicio de sesión',
	setup_network_title: 'Conecta el equipo a una red',
	setup_network_desc: 'Puedes hacerlo ahora o más tarde, en Configuración › Red.',
	setup_network_continue: 'Continuar',
	setup_network_later: 'Configurar más tarde',
	setup_tz_title: 'Elige la zona horaria del equipo',
	setup_tz_desc: 'Puedes hacerlo ahora o más tarde, en Configuración › Este equipo.',
	setup_tz_continue: 'Continuar',
	setup_tz_later: 'Configurar más tarde',
	setup_err_exists: 'Ya hay una cuenta con ese usuario o ese correo.',
	setup_err_create: 'No se pudo crear la cuenta. Revisa la conexión con el equipo.',
	setup_token_label: 'Token de arranque',
	setup_ph_token: 'Pega el token de arranque del equipo',
	setup_token_hint: 'Es obligatorio en un equipo ya preparado; en desarrollo, déjalo vacío.',
	setup_err_token: 'Falta el token de arranque o no es correcto. Revisa el token en el equipo.',
	setup_err_unavailable:
		'La configuración inicial no está disponible: este equipo no tiene un token de arranque.',
	setup_val_username_required: 'El nombre de usuario es obligatorio',
	setup_val_username_short: 'El nombre de usuario debe tener al menos 3 caracteres',
	setup_val_email_format: 'El correo no tiene un formato válido',
	setup_val_password_required: 'La contraseña es obligatoria',
	setup_val_password_mismatch: 'Las contraseñas no coinciden',

	// ── Welcome ──────────────────────────────────────────────────────────────

	// ── Camera controls ──────────────────────────────────────────────────────
	cam_panel_title: 'Controles de cámara',
	cam_panel_expand_aria: 'Control de cámara',
	cam_panel_collapse: 'Colapsar panel',
	cam_mode_single: 'Una cámara',
	cam_mode_double: 'Dos cámaras',
	cam_calibrated: 'Calibrada',
	cam_none_detected: 'Sin cámaras detectadas',
	cam_connected: 'Conectada',
	cam_fallback_name: 'Cámara',
	cam_reconnect: 'Reconectar cámaras',
	cam_reconnect_error: 'No se pudo reconectar',
	cam_section_basic: 'Ajustes básicos',
	cam_section_basic_info:
		'Cómo queda orientada la página, cuánta luz entra y en qué formato se guarda la imagen.',
	cam_section_focus: 'Enfoque',
	cam_section_focus_info: 'Ajusta el enfoque para que la imagen salga nítida.',
	cam_section_settings: 'Color y exposición',
	cam_section_settings_info:
		'Ajusta el color y la exposición para que el documento se vea con sus colores reales.',
	cam_live_controls_unavailable:
		'Estos controles se muestran cuando hay conectada una cámara que los admite.',
	cam_capabilities_failed:
		'El sistema de captura no está disponible, así que no se pueden mostrar estos controles. Presiona "Reconectar cámaras" y, si sigue igual, reinicia el equipo.',
	cam_orientation: 'Orientación',
	cam_rotate_ccw: 'Girar 90° a la izquierda',
	cam_rotate_cw: 'Girar 90° a la derecha',
	cam_shutter: 'Velocidad de obturación',
	cam_aperture: 'Apertura',
	cam_format: 'Formato',
	// The line under the format selector. RAW+JPEG differs by camera type.
	cam_format_note_raw_dslr:
		'La cámara guarda un archivo RAW (CR2) con un JPEG adentro. Captua extrae ese JPEG para mostrarlo.',
	cam_format_note_raw_chdk:
		'La cámara envía un archivo RAW (DNG) y un JPEG de la misma captura. Captua guarda los dos.',
	cam_format_note_jpeg: 'La cámara guarda solo un JPEG.',
	cam_focusing: 'Enfocando…',
	cam_autofocus: 'Enfoque automático',
	cam_manual_focus: 'Enfoque manual',
	cam_focus_slider_aria: 'Posición de foco (dioptrías)',
	cam_focus_infinity: 'Infinito (lejos)',
	cam_focus_macro: 'Macro (10 cm)',
	cam_zoom_reset_aria: 'Restablecer zoom a 1×',
	cam_zoom_reset: 'restablecer',
	cam_zoom_slider_aria: 'Zoom de cámara (ScalerCrop)',
	// DSLR note: fragments around the <strong>MF</strong>
	cam_dslr_note_p1: 'Pon el interruptor del lente en ',
	cam_dslr_note_p2: ' antes de capturar.',
	cam_dslr_note_p3: 'El enfoque automático (AF) bloquea las DSLR de Canon unos 12 segundos.',
	cam_dslr_af_warning: (mode: string) =>
		`El lente está en ${mode}. La captura puede quedarse bloqueada hasta que el interruptor del lente esté en MF.`,
	cam_wb: 'Balance de blancos',
	cam_wb_calibrate_aria: 'Calibrar el balance de blancos automáticamente',
	cam_wb_cancel_aria: 'Cancelar la muestra para el balance de blancos',
	cam_wb_sample_aria:
		'Tomar una muestra para el balance de blancos: toca un área blanca en la previsualización (experimental)',
	cam_wb_hint: 'Selecciona un área blanca o gris neutro en la previsualización.',
	cam_temperature: 'Temperatura',
	cam_tint: 'Tinte',
	cam_exposure: 'Exposición',
	cam_histogram: 'Histograma',
	cam_histogram_info:
		'Verifica que la imagen no pierda detalle en las zonas claras ni en las oscuras.',
	cam_histogram_empty: 'El histograma se muestra cuando hay imagen en la previsualización.',
	cam_focus_result: (dpt: number) => `Foco: ${dpt.toFixed(2).replace('.', ',')} dioptrías`,
	cam_af_failed: 'No se pudo enfocar automáticamente',
	cam_af_error: 'Error al enfocar automáticamente',
	cam_wb_calibrated: (temp: string) => `Balance de blancos calibrado${temp}`,
	cam_wb_failed: 'No se pudo calibrar el balance de blancos',
	cam_wb_error: 'Error al calibrar el balance de blancos',
	cam_wb_invalid_pixel: 'Píxel inválido — elige un área con luz',
	cam_wb_sampled: (r: string, b: string) =>
		`Balance de blancos ajustado con la muestra (R=${r}, B=${b})`,
	cam_wb_save_error: 'No se pudo guardar el balance de blancos',
	cam_wb_apply_error: 'No se pudo aplicar el balance de blancos',

	// ── Live view ────────────────────────────────────────────────────────────
	lv_reconnecting: 'Reconectando con la cámara…',
	lv_camera_left_alt: 'Cámara derecha · par/verso',
	lv_camera_right_alt: 'Cámara izquierda · impar/recto',
	lv_wb_click_hint: 'Selecciona un área blanca o gris neutro en la previsualización',
	lv_no_signal_left: 'Sin señal — Cámara derecha',
	lv_no_signal_right: 'Sin señal — Cámara izquierda',
	lv_no_signal: 'Sin señal',
	lv_check_hw: 'Verifica la conexión de la cámara',
	lv_camera_missing:
		'Cámara no detectada. Revisa que la cámara esté encendida y conectada, y luego presiona "Reconectar cámaras".',
	lv_camera_no_image:
		'La cámara está conectada, pero no envía ninguna imagen. Revisa que esté encendida y que su cable esté bien conectado, y luego presiona "Reconectar cámaras".',
	// The same, on a unit with Canon cameras, which have a power switch and a USB cable.
	lv_camera_no_image_usb:
		'La cámara está conectada, pero no envía ninguna imagen. Apágala y vuelve a encenderla. Si sigue igual, desconecta el cable USB de la cámara y vuelve a conectarlo.',
	lv_rotate_ccw: 'Girar a la izquierda',
	lv_rotate_cw: 'Girar a la derecha',
	// A camera named inside a sentence: by the page its role gives it (the
	// camera with role left photographs the even/verso page, on the right),
	// by its number, or, with one camera, plainly.
	lv_camera_in_sentence: (
		which: { role: 'left' | 'right' } | { number: number } | { single: true }
	): string =>
		'role' in which
			? `la cámara ${which.role === 'left' ? 'derecha' : 'izquierda'}`
			: 'number' in which
				? `la cámara ${which.number}`
				: 'la cámara',
	lv_orientation_save_failed: (camera: string): string =>
		`Captua no pudo guardar la orientación de ${camera}. Usará esta orientación en las capturas mientras esta pantalla siga abierta, pero si la recargas o vuelves a abrirla verás la anterior. Presiona "Reintentar" para guardar esta orientación.`,
	lv_controls_collapse: 'Ocultar controles',
	lv_controls_expand: 'Mostrar controles',
	lv_grid_settings: 'Ajustes de cuadrícula',
	lv_swap_orientation: 'Intercambiar las páginas de las dos cámaras',
	lv_orientation_swapped:
		'Intercambiar las páginas de las dos cámaras (ahora la cámara 2 fotografía la página par/verso)',
	lv_orientation_normal:
		'Intercambiar las páginas de las dos cámaras (ahora la cámara 1 fotografía la página par/verso)',
	lv_grid_modal_title: 'Cuadrícula y guías',
	lv_grid_modal_subtitle: 'Activa las ayudas visuales de encuadre.',
	lv_grid: 'Cuadrícula',
	lv_grid_desc: 'Mostrar una cuadrícula de 3×3 sobre la previsualización',
	lv_guides: 'Líneas guía',
	lv_guides_desc: 'Guías arrastrables (rojo)',
	// Capture key (foot pedal)
	lv_capture_key_current: (chord: string) => `Tecla de captura: ${chord}`,
	lv_capture_key_desc:
		'La tecla que presionas para hacer una captura en la pantalla de captura. Puedes presionarla en el teclado o enviarla desde otro dispositivo. Este ajuste es del equipo y vale en todos los navegadores.',
	lv_capture_key_learn: 'Presiona la tecla que quieres asignar o usa el dispositivo que la envía',
	lv_capture_key_learning: 'Presiona la tecla ahora…',
	lv_capture_key_reset: 'Usar la tecla predeterminada',
	lv_capture_key_note:
		'Mientras esta tecla esté asignada a la captura, presionarla ya no activa el botón seleccionado en la pantalla de captura. Si la tecla la envía un dispositivo distinto del teclado, configúralo para que envíe una sola pulsación, no una macro ni una repetición.',
	lv_capture_key_modifier_only: (modifier: string) =>
		`El dispositivo solo envió ${modifier}. Presiona la tecla que quieres asignar, no solo una tecla modificadora.`,
	lv_capture_key_unbindable:
		'El dispositivo envió una tecla que no se puede asignar a la captura. Intenta de nuevo.',
	lv_capture_key_space: 'Espacio',
	lv_capture_error: 'Error al capturar',
	lv_capture_not_ready: 'Cargando el volumen…',
	// A capture still in flight after 10 s, and one whose request ended in a
	// timeout while the unit may still have saved it (capture-check.ts).
	lv_capture_still_working:
		'La cámara está tardando más de lo normal. Espera a que Captua termine esta captura.',
	lv_capture_maybe_saved:
		'La cámara no respondió a tiempo. Puede que la captura se haya guardado: espera mientras Captua lo comprueba.',
	lv_capture_found: 'La captura se guardó.',
	lv_capture_not_saved: 'No se guardó ninguna captura. Revisa la cámara y vuelve a capturar.',
	// A capture whose outcome the check could not learn: what to check
	// depends on the attempt (capture-check.ts CaptureAttempt) and the mode.
	lv_capture_unknown: (attempt: 'new' | 'retake' | 'another', single: boolean): string =>
		'Captua no pudo comprobar si la captura se guardó. ' +
		(attempt === 'new'
			? single
				? 'Revisa la última imagen del volumen antes de volver a capturar.'
				: 'Revisa el último par de páginas del volumen antes de volver a capturar.'
			: attempt === 'retake'
				? single
					? 'Revisa esta imagen antes de volver a capturarla.'
					: 'Revisa este par de páginas antes de volver a capturarlo.'
				: single
					? 'Revisa las imágenes alrededor de esta antes de volver a capturar.'
					: 'Revisa los pares de páginas alrededor de este antes de volver a capturar.'),
	// A capture refused because the backend could not list the cameras (NEH-427).
	lv_capture_camera_list_unreadable: (single: boolean): string =>
		single
			? 'Captua no pudo leer la lista de cámaras, así que no hizo la captura. Revisa que la cámara esté encendida y que el cable USB esté conectado. Luego vuelve a capturar.'
			: 'Captua no pudo leer la lista de cámaras, así que no hizo la captura. Revisa que las dos cámaras estén encendidas y que los cables USB estén conectados. Luego vuelve a capturar.',
	lv_records_unread:
		'Captua no pudo cargar los registros de este volumen, así que todavía no se puede capturar.',
	lv_needs_stem: 'Para capturar imágenes de este volumen, primero hay que asignarle una raíz.',
	lv_needs_stem_link: 'Asignar la raíz',
	// Errors for a capture or retake the backend refused (capture-errors.ts).
	// No final period, like lv_capture_error in the on-screen notice;
	// lvm_retake_error adds one.
	lv_err_no_volume: 'Elige un volumen antes de capturar',
	lv_err_volume_not_found: 'Este volumen ya no está en el catálogo',
	lv_err_record_not_found: 'Este registro ya no está en el catálogo',
	lv_err_retake_volume:
		'Un registro solo se puede volver a capturar desde el volumen al que pertenece',
	lv_err_retake_mode: (mode: 'single' | 'dual'): string =>
		mode === 'dual'
			? 'Este registro se capturó con dos cámaras; para volver a capturarlo, elige "Dos cámaras"'
			: 'Este registro se capturó con una cámara; para volver a capturarlo, elige "Una cámara"',
	lv_err_camera_not_connected: (n: number) => `La cámara ${n} no está conectada`,
	lv_err_numbers_taken:
		'Captua no hizo la captura: ya hay archivos en el disco con los próximos números de captura de este volumen; avisa al administrador',
	lv_err_retake_status:
		'Solo se puede volver a capturar un registro en estado Capturado o Rechazado',
	lv_err_resolution_in_name:
		'Captua no puede incluir la resolución en el nombre de archivo de las capturas',
	lv_err_name_too_long:
		'Captua no hizo la captura: el nombre de archivo tendría más de 36 caracteres',
	lv_err_capture_limit:
		'Captua no hizo la captura: este volumen llegó al límite de 9999 capturas; hace falta un volumen nuevo',
	// NEH-380: the 507 `storage_reserve`, for whoever can free space and for everyone else.
	lv_err_storage_reserve_free:
		'Captua no hizo la captura: el almacenamiento está casi lleno y Captua necesita lo que queda para seguir funcionando; libera espacio en Configuración › Almacenamiento',
	lv_err_storage_reserve:
		'Captua no hizo la captura: el almacenamiento está casi lleno y Captua necesita lo que queda para seguir funcionando; pide a un administrador o a un operario que libere espacio',
	lv_capture_btn: 'Capturar',
	lv_zoom_in: 'Acercar',
	lv_zoom_out: 'Alejar',
	// NEH-334: units without a continuous preview show the last capture and
	// fetch a live frame only on request.
	lv_refresh_preview: 'Actualizar previsualización',
	lv_last_capture: 'Última captura',
	lv_preview_unsaved: 'Previsualización (sin guardar)',
	lv_preview_failed:
		'No se pudo obtener la previsualización. Presiona "Actualizar previsualización" para intentar de nuevo.',
	lv_thumb_empty: 'Sin capturas aún — usa el botón de captura',
	// NEH-388: the line over the strip and each thumbnail's name; `single`
	// when the screen captures with one camera, so a record is one image.
	lv_thumb_hint: (single: boolean): string =>
		single
			? 'Presiona una miniatura para ver la imagen o volver a capturarla.'
			: 'Presiona una miniatura para ver el par de páginas o volver a capturarlo.',
	lv_thumb_name: (title: string, single: boolean): string =>
		single
			? `${title}: ver la imagen o volver a capturarla`
			: `${title}: ver el par de páginas o volver a capturarlo`,
	// NEH-388: beside the capture button, the record captured or retaken last on this screen.
	lv_retake_last: (single: boolean): string =>
		single ? 'Volver a capturar la última imagen' : 'Volver a capturar el último par',
	// That record was changed on another screen between the capture and Confirm.
	lv_retake_last_changed: (single: boolean): string =>
		single
			? 'Captua no hizo la captura: la última imagen se modificó en otra pantalla.'
			: 'Captua no hizo la captura: el último par de páginas se modificó en otra pantalla.',
	// NEH-351: the capture screen opened with no volume.
	lv_setup_no_volume: 'Para capturar imágenes, primero elige un volumen.',
	// NEH-389: a turn left a camera 180° from the default of its page.
	lv_upside_down:
		'Una imagen al revés suele indicar que las páginas de las dos cámaras están intercambiadas. Revisa qué página fotografía cada cámara.',
	// NEH-335: a capture refused while a lens reads AF. `side` is the page a
	// camera takes ('left' is the right camera, as lv_camera_in_sentence).
	lv_af_title: (both: boolean): string =>
		both ? 'Los dos lentes están en AF' : 'Un lente está en AF',
	lv_af_body: (side: 'left' | 'right' | 'both' | 'single'): string =>
		side === 'both'
			? 'Las dos cámaras marcan AF. Con los lentes en AF, las cámaras pueden enfocar algo distinto de la página.'
			: `${side === 'left' ? 'La cámara derecha' : side === 'right' ? 'La cámara izquierda' : 'La cámara'} marca AF. Con el lente en AF, la cámara puede enfocar algo distinto de la página.`,
	lv_af_fix: (both: boolean): string =>
		both
			? 'Pon los dos lentes en MF o presiona "Reenfocar" para volver a ajustar el enfoque.'
			: 'Pon el lente en MF o presiona "Reenfocar" para volver a ajustar el enfoque.',
	lv_af_capture_anyway: 'Capturar de todos modos',
	lv_err_lens_af: (side: 'left' | 'right' | 'both' | 'single'): string =>
		`Captua no hizo la captura: ${side === 'left' ? 'la cámara derecha marca' : side === 'right' ? 'la cámara izquierda marca' : side === 'both' ? 'las dos cámaras marcan' : 'la cámara marca'} AF`,
	// NEH-339: the focus check of a DSLR unit, opened with "Reenfocar" or
	// by itself at the start of a session or after a break.
	focus_refocus: 'Reenfocar',
	focus_title: 'Revisar el enfoque',
	focus_step: (n: number, total: number) => `Paso ${n} de ${total}`,
	focus_af_title: 'Pon los lentes en AF',
	focus_camera_left: 'Cámara derecha · par/verso',
	focus_camera_right: 'Cámara izquierda · impar/recto',
	focus_mode_auto: 'AF',
	focus_mode_manual: 'MF',
	focus_mode_unknown: 'Sin lectura',
	focus_test_title: 'Capturas de prueba',
	focus_take: 'Hacer capturas de prueba',
	focus_take_again: 'Repetir las capturas',
	focus_taking: (s: number) => `Haciendo las capturas de prueba… ${s} s`,
	// The detail is dash_camera_capture_not_connected, in lowercase; a 504 has the focus_no_focus_ list instead.
	focus_test_failed: (detail?: string) =>
		detail
			? `No se pudo hacer la captura de prueba: ${detail}`
			: 'No se pudo hacer la captura de prueba',
	focus_test_empty: 'Todavía no hay captura de prueba',
	focus_mf_title: 'Pon los lentes en MF',
	focus_mf_warning: (side: 'left' | 'right' | 'both') =>
		side === 'both'
			? 'Las dos cámaras todavía marcan AF. Pon los dos lentes en MF antes de continuar.'
			: `La cámara ${side === 'left' ? 'derecha' : 'izquierda'} todavía marca AF. Pon su lente en MF antes de continuar.`,
	focus_mf_required: 'Para continuar, las dos cámaras tienen que marcar MF.',
	focus_next: 'Siguiente',
	focus_back: 'Atrás',
	focus_skip: 'Omitir',
	focus_continue: 'Continuar',
	focus_af_step_light:
		'Abre el libro en un par de páginas con texto, ponlo debajo de las cámaras y asegúrate de que haya suficiente luz sobre las páginas. No uses una página en blanco: la cámara no podría enfocarla.',
	focus_af_step_switch:
		'En un costado de cada lente hay un interruptor marcado AF / MF: córrelo a AF.',
	focus_af_step_tick: 'Cuando Captua lea AF en una cámara, lo indica aquí, junto a esa cámara.',
	focus_test_step_hold:
		'Sostén la página plana y quieta debajo de las cámaras, como cuando capturas.',
	focus_test_step_take:
		'Presiona la tecla de captura o "Hacer capturas de prueba". Cada cámara enfoca y luego hace la captura; esto puede tardar hasta 20 segundos.',
	focus_test_step_zoom: 'Acerca las dos capturas y revisa que el texto de la página se vea nítido.',
	focus_test_step_again: 'Si el texto no se ve nítido, repite las capturas.',
	focus_test_not_saved: 'Captua no guarda estas capturas.',
	// A camera on AF that found no focus (HTTP 504): a lead, four checks and a closing line.
	focus_no_focus_lead: 'La cámara no pudo enfocar y no hizo la captura. Revisa que:',
	focus_no_focus_cap: 'el lente no tenga la tapa puesta',
	focus_no_focus_light: 'haya suficiente luz sobre la página',
	focus_no_focus_glass: 'la página esté plana y quieta',
	focus_no_focus_page: 'haya una página con texto debajo de la cámara',
	focus_no_focus_again: 'Luego repite las capturas.',
	focus_focal: (mm: number) => `${String(mm).replace('.', ',')} mm`,
	focus_focal_mismatch: (left: number, right: number) =>
		`Las dos cámaras tienen distinto zoom (izquierda ${String(right).replace('.', ',')} mm, derecha ${String(left).replace('.', ',')} mm). Gira el anillo de zoom de uno de los lentes hasta que las dos cifras coincidan y repite las capturas.`,
	focus_steps_show: 'Ver los pasos',
	focus_steps_hide: 'Ocultar los pasos',
	focus_mf_step_switch: 'Vuelve a correr el interruptor de cada lente a MF.',
	focus_mf_step_ring:
		'No toques el anillo de enfoque: si lo giras, se pierde el enfoque que acabas de ajustar.',
	focus_mf_step_tick: 'Cuando Captua lea MF en una cámara, lo indica aquí, junto a esa cámara.',
	focus_continue_anyway: 'Continuar de todos modos',
	// NEH-339: the camera check, opened from the capture screen with
	// "Revisar cámaras". Side is the page a camera takes.
	camcheck_open: 'Revisar cámaras',
	camcheck_title: 'Revisión de cámaras',
	camcheck_back: 'Volver a la pantalla de captura',
	camcheck_left_page: 'Cámara derecha · par/verso',
	camcheck_right_page: 'Cámara izquierda · impar/recto',
	camcheck_chip_aria: (side: 'left' | 'right') =>
		`${side === 'left' ? 'Cámara derecha · par/verso' : 'Cámara izquierda · impar/recto'}: ver detalles`,
	camcheck_not_reachable: 'sin conexión',
	camcheck_no_capture: 'Todavía no hay captura de prueba',
	camcheck_taking: 'Haciendo la captura de prueba…',
	// The detail is dash_camera_capture_not_connected or _timeout, in lowercase.
	camcheck_test_failed: (detail?: string) =>
		detail
			? `Captua no pudo hacer la captura de prueba: ${detail}`
			: 'Captua no pudo hacer la captura de prueba',
	camcheck_frame_unreachable: 'Captua no pudo comunicarse con esta cámara.',
	camcheck_unreachable_title: (side: 'left' | 'right') =>
		`Captua no pudo comunicarse con la cámara ${side === 'left' ? 'derecha' : 'izquierda'}.`,
	camcheck_unreachable_body:
		'Revisa que la cámara esté encendida y que el cable USB esté conectado. Luego repite las capturas de prueba.',
	camcheck_devices_failed: 'Captua no pudo leer la lista de cámaras.',
	camcheck_idle: 'Haz capturas de prueba para revisar el zoom y el enfoque.',
	camcheck_zoom: 'Zoom',
	camcheck_zoom_both: 'Zoom · las dos cámaras',
	camcheck_zoom_each: 'Zoom · cada cámara',
	camcheck_zoom_in: (who: 'both' | 'left' | 'right') =>
		who === 'both' ? 'Acercar' : `Acercar, cámara ${who === 'left' ? 'derecha' : 'izquierda'}`,
	camcheck_zoom_out: (who: 'both' | 'left' | 'right') =>
		who === 'both' ? 'Alejar' : `Alejar, cámara ${who === 'left' ? 'derecha' : 'izquierda'}`,
	// After the step shown: the last step, from the cameras' zoom_steps.
	camcheck_zoom_of: (last: number) => `de ${last}`,
	camcheck_adjust_separately: 'Ajustar por separado',
	camcheck_adjust_together: 'Ajustar juntas',
	camcheck_match: 'Igualar',
	camcheck_zoom_first:
		'Primero haz capturas de prueba: Captua puede ajustar el zoom cuando cada cámara haya hecho una.',
	// The detail is the backend's, in English.
	camcheck_zoom_failed: (side: 'left' | 'right', detail?: string) => {
		const camera = `la cámara ${side === 'left' ? 'derecha' : 'izquierda'}`;
		return detail
			? `Captua no pudo ajustar el zoom de ${camera}: ${detail}`
			: `Captua no pudo ajustar el zoom de ${camera}.`;
	},
	camcheck_stale: 'Se cambió el zoom después de estas capturas. Repite las capturas de prueba.',
	camcheck_focal_hint:
		'Captua lee la distancia focal de cada cámara en las capturas de prueba. Para cambiarla, gira el anillo de zoom del lente.',
	camcheck_focal_read: 'Captua leyó estas distancias en las capturas de prueba.',
	camcheck_focal_value: (mm: number) => String(mm).replace('.', ','),
	camcheck_mm: 'mm',
	camcheck_focal_differ_title: 'Las dos cámaras tienen distinta distancia focal.',
	camcheck_focal_differ_body:
		'Gira el anillo de zoom de uno de los lentes hasta que las dos cifras coincidan. Luego repite las capturas de prueba.',
	camcheck_focus: 'Enfoque',
	camcheck_focus_hint:
		'Presiona "1:1" en una captura para verla en tamaño real. El texto debe verse nítido.',
	camcheck_full_size_aria: (side: 'left' | 'right') =>
		`${side === 'left' ? 'Cámara derecha · par/verso' : 'Cámara izquierda · impar/recto'}: tamaño real (1:1)`,
	camcheck_discarded: 'Captua no guarda las capturas de prueba en el volumen.',
	// NEH-389: what a correct pair looks like, beside the two test captures.
	camcheck_right_page_hint:
		'La imagen marcada impar/recto debe mostrar la página que queda a la derecha en el volumen abierto.',
	camcheck_take: 'Hacer capturas de prueba',
	camcheck_viewer_title: 'Capturas de prueba en tamaño real',
	camcheck_viewer_hint:
		'Arrastra una captura para mover las dos. Revisa que el texto se vea nítido en las dos páginas.',
	camcheck_details_title: 'Cámaras',
	camcheck_details_camera: (side: 'left' | 'right'): string =>
		side === 'left' ? 'Cámara derecha · par/verso' : 'Cámara izquierda · impar/recto',
	camcheck_connection: 'Conexión',
	camcheck_connected: 'Conectada',
	camcheck_cannot_reach: 'Captua no puede comunicarse con la cámara',
	camcheck_model: 'Modelo',
	camcheck_turn_aria: (side: 'left' | 'right') =>
		`Girar la captura de la página ${side === 'left' ? 'par/verso' : 'impar/recto'} 90° en el sentido de las manecillas del reloj`,
	camcheck_turn_title: 'Girar 90° en el sentido de las manecillas del reloj',
	// ── "¿Qué cámara es cuál?" (NEH-343) ──────────────────────────────────────
	camwhich_open: 'Cambiar la página de cada cámara',
	camwhich_ask_title: '¿Cuál de las dos imágenes es la página impar/recto?',
	camwhich_identity_title: 'Captua no puede identificar una de las cámaras',
	camwhich_identity_body:
		'Avisa al administrador: tiene que configurar esta cámara para que Captua la pueda identificar. Mientras tanto, nadie puede capturar en este equipo.',
	// NEH-363: asignarle el identificador a una cámara CHDK desde "¿Qué cámara es cuál?"; cómo se identifica una cámara gphoto2.
	camwhich_identity_body_admin:
		'Captua distingue las cámaras por un identificador que escribe en la tarjeta de memoria de cada una, y una de ellas no lo tiene. Presiona "Asignarle un identificador a la cámara" para que Captua lo escriba. Después, Captua te preguntará qué página fotografía cada cámara.',
	camwhich_identity_assign: 'Asignarle un identificador a la cámara',
	camwhich_identity_assigning:
		'Captua está escribiendo el identificador en la tarjeta de la cámara…',
	camwhich_identity_err_failed:
		'Captua no pudo escribir el identificador en la tarjeta de la cámara. Revisa que la cámara esté encendida y conectada, y vuelve a intentarlo.',
	camwhich_identity_body_admin_none:
		'Captua no puede asignarle un identificador a la cámara desde esta pantalla. Puede ser que ya lea su número de serie, que cada página ya tenga una cámara asignada o que la cámara no aparezca en la lista. Revisa que solo estén conectadas las dos cámaras de este equipo y luego presiona "Reconectar cámaras". Mientras tanto, nadie puede capturar en este equipo.',
	camwhich_identity_err_conflict:
		'Captua no pudo escribir el identificador porque otra cámara ya tiene ese identificador o ya está asignada a la misma página. Presiona "Reconectar cámaras" y vuelve a intentarlo.',
	camwhich_identity_body_serial:
		'Captua identifica estas cámaras por su número de serie y no pudo leer el de una de ellas. Apaga y vuelve a encender esa cámara, revisa que el cable USB esté bien conectado y luego presiona "Reconectar cámaras". Mientras tanto, nadie puede capturar en este equipo.',
	camwhich_one_title: 'Captua necesita las dos cámaras conectadas',
	camwhich_one_body:
		'Revisa que las dos cámaras estén encendidas y que los cables USB estén conectados. Luego presiona "Reconectar cámaras".',
	camwhich_check_again: 'Reconectar cámaras',
	camwhich_rescanning: 'Captua está reconectando las cámaras…',
	camwhich_rescan_failed: 'Captua no pudo reconectar las cámaras.',
	camwhich_leave: 'Salir de la pantalla de captura',
	camwhich_loading: 'Captua está leyendo la lista de cámaras…',
	camwhich_lead_unconfirmed: 'Captua no sabe qué página fotografía cada cámara.',
	camwhich_lead_conflict: 'Captua tiene las dos cámaras registradas para la misma página.',
	camwhich_lead_pair_changed:
		'Estas no son las dos cámaras que se confirmaron la última vez en este equipo.',
	camwhich_lead_port:
		'Una cámara está conectada a un puerto USB distinto del que usaba cuando se confirmó su página. Revisa que cada imagen corresponda a la página que indica su etiqueta.',
	camwhich_how:
		'Presiona la imagen de la página impar/recto. Si una imagen está de lado o al revés, gírala.',
	camwhich_needed: 'Captua necesita esta respuesta antes de que puedas capturar.',
	camwhich_camera: (n: number) => `Cámara ${n}`,
	camwhich_pick_aria: (n: number) => `La cámara ${n} fotografía la página impar/recto`,
	camwhich_turn_aria: (n: number) =>
		`Girar la imagen de la cámara ${n} 90° en el sentido de las manecillas del reloj`,
	camwhich_guess: (side: 'left' | 'right') =>
		`Captua cree que es la página ${side === 'left' ? 'par/verso' : 'impar/recto'}`,
	camwhich_frame_busy: 'Pidiéndole una imagen a la cámara…',
	camwhich_frame_failed: 'Captua no pudo obtener una imagen de esta cámara.',
	camwhich_refresh: 'Actualizar',
	camwhich_confirm: 'Confirmar',
	camwhich_err_not_connected:
		'Captua no pudo guardar la respuesta porque una cámara ya no estaba conectada. Revisa que las dos cámaras estén conectadas y vuelve a presionar la imagen de la página impar/recto.',
	camwhich_err_identity:
		'Captua no pudo guardar la respuesta porque no puede identificar una de las cámaras. Avisa al administrador.',
	camwhich_err_unavailable:
		'Captua no pudo guardar qué página fotografía cada cámara. Vuelve a intentarlo en un momento.',
	camwhich_err_failed: 'Captua no pudo guardar qué página fotografía cada cámara.',
	tb_go_to_review: 'Revisar',
	tb_go_to_review_title: 'Volver a la revisión de este volumen',
	tb_breadcrumb_nav: 'Proyecto y volumen en curso',
	tb_back: 'Volver',
	tb_current_user: 'Usuario actual',
	lvm_retake: 'Volver a capturar',
	lvm_retake_confirm:
		'¿Volver a capturar este registro? Captua guardará las imágenes actuales como versiones anteriores.',
	lvm_retaking: 'Capturando imagen de reemplazo…',
	// The retake modal opens on the thumbnails; these switch to full size and back (0.3.1).
	lvm_full_size: 'Ver en tamaño completo',
	lvm_thumbnails: 'Ver miniaturas',
	// `message` is a sentence of its own, with or without a final period.
	lvm_retake_error: (message: string) =>
		`No se pudo volver a capturar el registro. ${message.endsWith('.') ? message : `${message}.`} Se conservaron las imágenes originales.`,

	// ── Offsite catalogue copy (NEH-266) ─────────────────────────────────────
	// `day` says whether the copy is from today, yesterday or earlier, in local
	// time; `date` is the formatted date and is used only in the last case.
	backup_ind_current: (day: 'today' | 'yesterday' | 'earlier', date: string) =>
		day === 'today'
			? 'Catálogo copiado hoy'
			: day === 'yesterday'
				? 'Catálogo copiado ayer'
				: `Catálogo copiado el ${date}`,
	// A copy more than 36 hours old is never from today.
	backup_ind_stale: (day: 'today' | 'yesterday' | 'earlier', date: string) =>
		day === 'yesterday' ? 'Catálogo sin copia desde ayer' : `Catálogo sin copia desde el ${date}`,
	backup_ind_never: 'Catálogo sin copia verificada',
	backup_ind_off: 'Copia externa sin configurar',
	backup_ind_local: 'Catálogo solo en el escáner',
	backup_ind_unknown: 'No se pudo consultar el estado de la copia externa',
	backup_section_title: 'Copia externa',
	backup_section_desc:
		'Una vez al día, Captua copia el catálogo al destino que se configuró al instalar el equipo y verifica que la copia está completa.',
	backup_section_catalogue:
		'El catálogo es la base de datos que relaciona cada imagen con su proyecto, su volumen y el lugar que ocupa en él.',
	backup_section_scope: 'Esta copia no incluye los archivos de imagen.',
	backup_cfg_current: (day: 'today' | 'yesterday' | 'earlier', date: string, time: string) => {
		const at = `${time.startsWith('01:') ? 'a la' : 'a las'} ${time}`;
		if (day === 'today') return `Copia verificada hoy ${at}.`;
		if (day === 'yesterday') return `Copia verificada ayer ${at}.`;
		return `Copia verificada el ${date} ${at}.`;
	},
	backup_cfg_stale: (day: 'today' | 'yesterday' | 'earlier', date: string) =>
		day === 'yesterday'
			? 'La última copia verificada es de ayer.'
			: `La última copia verificada es del ${date}.`,
	backup_cfg_never: 'Todavía no se ha verificado ninguna copia.',
	backup_cfg_retry:
		'Mientras el equipo está encendido, Captua vuelve a intentar la copia cada cierto tiempo.',
	backup_cfg_off: 'La copia externa no está configurada en este equipo.',
	backup_cfg_local: 'En el modo actual, Captua guarda el catálogo solo en este equipo.',
	backup_cfg_unknown: 'No se pudo consultar el estado de la copia externa.',
	backup_cfg_last_file: 'Archivo de la última copia',
	backup_cfg_locked:
		'Esta configuración se define al instalar el equipo y no se puede cambiar desde aquí.',

	// ── Offsite copy of the images (NEH-248, offsite-state.ts) ─────────────
	offsite_vol_label: 'Copia externa de este volumen',
	offsite_vol_received: (verified: number, total: number) =>
		`Copia externa completa: ${formatCount(verified, 'es')} de ${formatCount(total, 'es')} archivos verificados`,
	offsite_vol_uploading: (verified: number, total: number, pending: number) =>
		`Copia externa en curso: ${formatCount(verified, 'es')} de ${formatCount(total, 'es')} archivos verificados, ${formatCount(pending, 'es')} ${pending === 1 ? 'pendiente' : 'pendientes'}`,
	offsite_vol_attention: (refused: number, verified: number, total: number, pending: number) =>
		`${refused === 1 ? '1 archivo requiere' : `${formatCount(refused, 'es')} archivos requieren`} atención · ${formatCount(verified, 'es')} de ${formatCount(total, 'es')} verificados, ${formatCount(pending, 'es')} ${pending === 1 ? 'pendiente' : 'pendientes'}`,
	offsite_attention_help:
		'En la copia externa ya hay otro archivo con el mismo nombre. Avisa al administrador.',
	offsite_vol_empty: 'Copia externa: todavía no hay archivos para copiar',
	offsite_vol_no_stem: 'Sin copia externa: este volumen no tiene raíz',
	offsite_vol_off: 'Copia externa de imágenes sin configurar',
	offsite_vol_misconfigured: 'Copia externa de imágenes mal configurada',
	offsite_vol_mode_off:
		'Solo en el escáner: Captua guarda las imágenes de este volumen en el equipo',
	// A volume Captua keeps on the unit (NEH-320).
	offsite_vol_kept: 'Captua guarda las imágenes de este volumen solo en el equipo',
	kept_release_action: 'Incluir en el modo actual',
	kept_release_title: '¿Incluir este volumen en el modo actual?',
	kept_release_body:
		'Captua copiará las imágenes de este volumen fuera del equipo, como las de cualquier otro volumen. En el modo Fisqua, además, comprobará con Fisqua el código de referencia del volumen y después lo enviará a Fisqua.',
	kept_release_inside:
		'Si este volumen contiene otros volúmenes que Captua guarda solo en este equipo, Captua también los incluirá en el modo actual.',
	kept_keep_action: 'Guardar solo en este equipo',
	kept_keep_title: '¿Guardar este volumen solo en este equipo?',
	kept_keep_body:
		'Captua guarda las imágenes de este volumen solo en este equipo y lo envía a Fisqua solo cuando un administrador lo incluya.',
	kept_keep_inside:
		'Si este volumen contiene otros volúmenes, Captua también los guarda solo en este equipo.',
	kept_err_already_left:
		'Captua ya copió fuera del equipo archivos de este volumen o de algún volumen que está dentro de él, o envió alguno de estos volúmenes a Fisqua. Por eso ya no puede guardar este volumen solo en este equipo.',
	kept_err_already_kept: 'Captua ya guarda este volumen solo en este equipo.',
	kept_err_not_kept: 'Captua ya incluye este volumen en el modo actual.',
	kept_err_kept_parent:
		'Este volumen está dentro de otro que Captua guarda solo en este equipo. Incluye primero ese otro volumen en el modo actual y Captua incluirá este con él.',
	kept_err_other: 'Captua no pudo hacer el cambio. Intenta de nuevo.',
	pd_kept_on_unit: 'Guardar solo en este equipo',
	pd_kept_on_unit_offline:
		'En el modo "Solo en el escáner", Captua guarda cada volumen nuevo solo en este equipo.',
	pd_kept_on_unit_help:
		'Para volúmenes de prueba: Captua guarda sus imágenes solo en este equipo y no comprueba su código de referencia con Fisqua hasta que un administrador lo incluya.',
	offsite_vol_unknown: 'No se pudo consultar la copia externa de este volumen',
	offsite_last_verified: (
		day: 'today' | 'yesterday' | 'earlier',
		date: string,
		time: string
	): string => {
		const at = `${time.startsWith('01:') ? 'a la' : 'a las'} ${time}`;
		if (day === 'today') return `última verificación: hoy ${at}`;
		if (day === 'yesterday') return `última verificación: ayer ${at}`;
		return `última verificación: el ${date} ${at}`;
	},
	offsite_unit_title: 'Archivos de imagen',
	offsite_unit_off:
		'La copia externa de los archivos de imagen no está configurada en este equipo.',
	offsite_unit_mode_off:
		'En el modo actual, Captua guarda los archivos de imagen solo en este equipo.',
	offsite_unit_misconfigured:
		'La copia externa de los archivos de imagen no está bien configurada en este equipo. Avisa al administrador.',
	offsite_unit_empty: 'Todavía no hay archivos de imagen para copiar.',
	offsite_unit_volumes: (received: number, volumes: number) =>
		`${formatCount(received, 'es')} de ${formatCount(volumes, 'es')} ${volumes === 1 ? 'volumen' : 'volúmenes'} con copia externa completa.`,
	offsite_unit_files: (verified: number, total: number, pending: number) =>
		`${formatCount(verified, 'es')} de ${formatCount(total, 'es')} archivos verificados, ${formatCount(pending, 'es')} ${pending === 1 ? 'pendiente' : 'pendientes'}.`,
	offsite_unit_refused: (refused: number): string =>
		refused === 1
			? '1 archivo requiere atención.'
			: `${formatCount(refused, 'es')} archivos requieren atención.`,
	offsite_cfg_last_verified: (
		day: 'today' | 'yesterday' | 'earlier',
		date: string,
		time: string
	): string => {
		const at = `${time.startsWith('01:') ? 'a la' : 'a las'} ${time}`;
		if (day === 'today') return `Último archivo verificado hoy ${at}.`;
		if (day === 'yesterday') return `Último archivo verificado ayer ${at}.`;
		return `Último archivo verificado el ${date} ${at}.`;
	},
	offsite_cfg_never: 'Todavía no se ha verificado ningún archivo.',

	// ── Delivery to Fisqua (fisqua-state.ts) ──────────────────────────────
	// `day`, `date` and `time` as in offsite_last_verified.
	fisqua_vol_label: 'Envío de este volumen a Fisqua',
	fisqua_when: (day: 'today' | 'yesterday' | 'earlier', date: string, time: string): string => {
		const at = `${time.startsWith('01:') ? 'a la' : 'a las'} ${time}`;
		if (day === 'today') return `hoy ${at}`;
		if (day === 'yesterday') return `ayer ${at}`;
		return `el ${date} ${at}`;
	},
	fisqua_out_none: 'Todavía no se ha enviado a Fisqua',
	fisqua_out_waiting: 'Captua lo enviará a Fisqua cuando la copia externa esté completa',
	fisqua_out_sending: 'Captua está enviando el manifiesto de captura a Fisqua',
	fisqua_out_failed: (
		day: 'today' | 'yesterday' | 'earlier',
		date: string,
		time: string
	): string => {
		const at = `${time.startsWith('01:') ? 'a la' : 'a las'} ${time}`;
		const when =
			day === 'today' ? `hoy ${at}` : day === 'yesterday' ? `ayer ${at}` : `el ${date} ${at}`;
		return `Captua no pudo enviar el manifiesto de captura a Fisqua; lo intentará de nuevo ${when}`;
	},
	fisqua_out_failed_no_time:
		'Captua no pudo enviar el manifiesto de captura a Fisqua; lo intentará de nuevo',
	fisqua_out_not_exportable:
		'No se envió a Fisqua: Captua no puede generar el manifiesto de captura',
	fisqua_out_refused_by_fisqua: 'Fisqua rechazó el manifiesto de captura',
	fisqua_out_delivered: 'Enviado a Fisqua; a la espera de que Fisqua informe el estado',
	fisqua_out_superseded:
		'No se envió: el volumen se volvió a enviar a revisión y el nuevo envío lo reemplazó',
	fisqua_out_withdrawn: 'No se envió: el volumen se retiró de revisión',
	fisqua_st_received: 'Fisqua recibió el volumen',
	fisqua_st_registered: 'Fisqua registró el volumen',
	fisqua_st_preparing_review: 'Fisqua está preparando el volumen para la revisión de captura',
	fisqua_st_in_capture_qc: 'Fisqua está revisando la captura del volumen',
	fisqua_st_retakes_requested: 'Fisqua pide volver a capturar algunos registros',
	fisqua_st_approved: 'Fisqua aprobó la captura de todos los registros',
	fisqua_st_queued: 'En cola en Fisqua',
	fisqua_st_running: 'Fisqua está procesando el volumen',
	fisqua_st_review_pending: 'Las imágenes procesadas están a la espera de revisión en Fisqua',
	fisqua_st_published: 'Publicado en Fisqua',
	fisqua_st_refused: 'Fisqua rechazó el volumen',
	fisqua_st_superseded: 'Fisqua reemplazó este manifiesto por uno posterior',
	fisqua_st_failed: 'Fisqua no pudo procesar el volumen',
	fisqua_st_unknown: 'Fisqua todavía no tiene registro de este volumen',
	fisqua_st_other: 'Fisqua informa un estado que esta versión de Captua no reconoce',
	fisqua_checked: (day: 'today' | 'yesterday' | 'earlier', date: string, time: string): string => {
		const at = `${time.startsWith('01:') ? 'a la' : 'a las'} ${time}`;
		if (day === 'today') return `consultado hoy ${at}`;
		if (day === 'yesterday') return `consultado ayer ${at}`;
		return `consultado el ${date} ${at}`;
	},
	fisqua_problems: (n: number): string =>
		n === 1 ? '1 problema' : `${formatCount(n, 'es')} problemas`,
	fisqua_notes: (n: number): string => (n === 1 ? '1 nota' : `${formatCount(n, 'es')} notas`),
	fisqua_more: (n: number): string => `y ${formatCount(n, 'es')} más`,
	fisqua_note_unlisted_object: (key: string): string =>
		`La copia externa tiene un archivo que no aparece en el manifiesto de captura: ${key}`,
	fisqua_note_missing_object: (key: string): string =>
		`Un archivo del manifiesto de captura no está en la copia externa, pero Fisqua no lo usa para procesar el volumen. Archivo: ${key}`,
	fisqua_rule_bad_request:
		'Fisqua rechazó el manifiesto de captura por un error de formato, sin señalar el problema concreto.',
	fisqua_rule_payload_too_large:
		'Fisqua rechazó el manifiesto de captura por ser demasiado grande, sin señalar ningún problema concreto.',
	// Fisqua's own text, as it sent it.
	fisqua_problem_from_fisqua: (message: string): string => `Mensaje de Fisqua: ${message}`,
	fisqua_incident_object_missing:
		'Fisqua no encontró en la copia externa algunos archivos que Captua ya había verificado allí. Avisa al administrador: tiene que revisar la copia externa y averiguar qué pasó con ellos. Abajo aparece la lista de los archivos que faltan.',
	fisqua_role_single: 'Imagen única',
	fisqua_kind_capture: 'Archivo original',
	fisqua_kind_preview: 'Vista previa',
	fisqua_history: (n: number): string => `Envíos anteriores (${formatCount(n, 'es')})`,
	fisqua_cfg_token:
		'Fisqua no acepta el token configurado en este equipo, así que Captua dejó de enviarle volúmenes y de consultar en qué estado están. Avisa al administrador: tiene que corregir CAPTUA_FISQUA_TOKEN y reiniciar Captua.',
	fisqua_cfg_not_found:
		'Fisqua no reconoce la dirección configurada en este equipo, así que Captua dejó de enviarle volúmenes y de consultar en qué estado están. Avisa al administrador: tiene que corregir CAPTUA_FISQUA_ENV, CAPTUA_FISQUA_BASE_URL o CAPTUA_OFFSITE_TENANT y reiniciar Captua.',
	fisqua_cfg_redirect:
		'La dirección de Fisqua configurada en este equipo redirige a otra. Captua no sigue esa redirección, para que el token no llegue a otro sitio, y dejó de enviarle volúmenes a Fisqua y de consultar en qué estado están. Avisa al administrador: tiene que corregir CAPTUA_FISQUA_ENV o CAPTUA_FISQUA_BASE_URL y reiniciar Captua.',
	fisqua_cfg_version:
		'Fisqua no puede leer los manifiestos de captura de esta versión de Captua, así que Captua dejó de enviarle volúmenes y de consultar en qué estado están. Avisa al administrador: tiene que actualizar Captua, o pedir que actualicen Fisqua.',
	fisqua_cfg_other:
		'Fisqua no acepta la configuración de este equipo, así que Captua dejó de enviarle volúmenes y de consultar en qué estado están. Avisa al administrador: tiene que revisar la configuración de Fisqua y reiniciar Captua.',
	fisqua_unit_title: 'Fisqua',
	fisqua_unit_off: 'El envío a Fisqua no está configurado en este equipo.',
	fisqua_unit_env_production:
		'Captua envía a Fisqua el manifiesto de captura de cada volumen cuando el volumen está en revisión y su copia externa está completa.',
	fisqua_unit_env_staging:
		'Captua envía el manifiesto de captura de cada volumen al servicio de pruebas de Fisqua (staging) cuando el volumen está en revisión y su copia externa está completa.',
	fisqua_unit_send_none: 'Captua no ha enviado nada a Fisqua desde el último reinicio.',
	fisqua_unit_send_done: (
		delivered: number,
		refused: number,
		failed: number,
		waiting: number
	): string =>
		`Último envío: ${formatCount(delivered, 'es')} ${delivered === 1 ? 'entregado' : 'entregados'}, ${formatCount(refused, 'es')} ${refused === 1 ? 'rechazado' : 'rechazados'}, ${formatCount(failed, 'es')} por reintentar, ${formatCount(waiting, 'es')} a la espera de la copia externa.`,
	fisqua_unit_send_config_error:
		'Último envío: detenido por el error de configuración que se indica abajo.',
	fisqua_unit_send_error:
		'Captua no pudo terminar el último envío. Lo intentará de nuevo después de la próxima subida de imágenes a la copia externa.',
	fisqua_unit_send_stopped:
		'Captua interrumpió el último envío antes de terminarlo y lo retomará después de la próxima subida de imágenes a la copia externa.',
	fisqua_unit_send_other: 'Captua no le envió nada a Fisqua en la última ronda de envíos.',
	fisqua_unit_poll_none:
		'Captua no le ha preguntado a Fisqua por el estado de ningún volumen desde el último reinicio.',
	fisqua_unit_poll_done: (asked: number, answered: number): string =>
		`Última consulta de estado: Captua preguntó por ${asked === 1 ? '1 volumen' : `${formatCount(asked, 'es')} volúmenes`} y Fisqua informó el estado de ${formatCount(answered, 'es')}.`,
	fisqua_unit_poll_config_error:
		'Última consulta de estado: detenida por el error de configuración que se indica abajo.',
	fisqua_unit_poll_error:
		'Captua no pudo terminar la última consulta de estado. Volverá a consultar más tarde.',
	fisqua_unit_poll_cooling:
		'Última consulta de estado: Fisqua pidió esperar. Captua volverá a consultar más tarde.',
	fisqua_unit_poll_other:
		'En la última consulta, Captua no le preguntó a Fisqua por ningún volumen.',

	// ── Freeing space on the card and restoring (NEH-248, offsite-free.ts) ──
	offsite_vol_stored: 'Copia externa completa',
	offsite_vol_freed: (files: number, bytes: number): string =>
		`${files === 1 ? '1 archivo liberado' : `${formatCount(files, 'es')} archivos liberados`} de la tarjeta (${formatBytes(bytes, 'es')})`,
	offsite_manage_open: 'Espacio en la tarjeta',
	offsite_manage_intro:
		'Al liberar espacio, Captua quita de la tarjeta de memoria las imágenes y vistas previas de este volumen que ya están verificadas en la copia externa. Conserva las miniaturas, así que el volumen se puede seguir consultando.',
	offsite_free_action: 'Liberar espacio en la tarjeta',
	offsite_restore_action: 'Restaurar en la tarjeta',
	offsite_planning: 'Captua está revisando qué se puede liberar…',
	offsite_free_confirm_title: '¿Liberar espacio en la tarjeta?',
	offsite_plan_will_free: (files: number, bytes: number): string =>
		files === 1
			? `Captua quitará 1 archivo (${formatBytes(bytes, 'es')}) de la tarjeta. Seguirá guardado en la copia externa.`
			: `Captua quitará ${formatCount(files, 'es')} archivos (${formatBytes(bytes, 'es')}) de la tarjeta. Seguirán guardados en la copia externa.`,
	// NEH-380: whether freed files can be brought back to this unit (`restorable`).
	offsite_free_restorable:
		'Más adelante, un administrador puede restaurar estos archivos en la tarjeta.',
	offsite_free_not_restorable:
		'Los archivos seguirán guardados en la copia externa, pero este equipo no puede leerla: desde aquí no será posible restaurarlos en la tarjeta ni exportar el volumen.',
	offsite_free_check_note:
		'Antes de quitar cada archivo, Captua vuelve a comparar su checksum con el de la copia externa. Puede tardar varios minutos.',
	offsite_plan_nothing: 'Captua no encontró archivos que se puedan liberar en este volumen.',
	offsite_plan_left: (n: number): string =>
		n === 1
			? 'Captua dejará 1 archivo en la tarjeta:'
			: `Captua dejará ${formatCount(n, 'es')} archivos en la tarjeta:`,
	offsite_free_confirm: 'Liberar espacio',
	offsite_running_free: 'Captua está liberando espacio en la tarjeta…',
	offsite_running_close_note:
		'Puedes cerrar esta ventana: Captua seguirá trabajando y verás el resultado en la línea de la copia externa del volumen.',
	offsite_free_done_title: 'Captua terminó de liberar espacio',
	offsite_free_done: (files: number, bytes: number): string =>
		files === 0
			? 'Captua no quitó ningún archivo de la tarjeta.'
			: files === 1
				? `Captua quitó 1 archivo (${formatBytes(bytes, 'es')}) de la tarjeta.`
				: `Captua quitó ${formatCount(files, 'es')} archivos (${formatBytes(bytes, 'es')}) de la tarjeta.`,
	offsite_done_left: (n: number): string =>
		n === 1
			? 'Captua dejó 1 archivo en la tarjeta:'
			: `Captua dejó ${formatCount(n, 'es')} archivos en la tarjeta:`,
	offsite_restore_confirm_title: '¿Restaurar el volumen en la tarjeta?',
	offsite_restore_confirm_body: (files: number, bytes: number): string =>
		files === 1
			? `Captua traerá de la copia externa el archivo liberado (${formatBytes(bytes, 'es')}), comprobará su checksum y lo pondrá de nuevo en su lugar en la tarjeta.`
			: `Captua traerá de la copia externa los ${formatCount(files, 'es')} archivos liberados (${formatBytes(bytes, 'es')}), comprobará el checksum de cada uno y los pondrá de nuevo en su lugar en la tarjeta.`,
	offsite_restore_space_note:
		'Asegúrate de que la tarjeta tenga ese espacio libre. Puede tardar bastante, según la conexión.',
	offsite_restore_confirm: 'Restaurar',
	offsite_running_restore: 'Captua está restaurando los archivos en la tarjeta…',
	offsite_restore_done_title: 'Captua terminó de restaurar el volumen',
	offsite_restore_done: (files: number, bytes: number): string =>
		files === 0
			? 'Captua no restauró ningún archivo.'
			: files === 1
				? `Captua restauró 1 archivo (${formatBytes(bytes, 'es')}) en la tarjeta.`
				: `Captua restauró ${formatCount(files, 'es')} archivos (${formatBytes(bytes, 'es')}) en la tarjeta.`,
	offsite_restore_left: (n: number): string =>
		n === 1
			? 'Captua no pudo restaurar 1 archivo:'
			: `Captua no pudo restaurar ${formatCount(n, 'es')} archivos:`,
	offsite_err_no_stem:
		'Este volumen no tiene raíz, así que ninguno de sus archivos está en la copia externa y no hay nada que liberar ni restaurar.',
	offsite_err_not_received:
		'Todavía hay archivos de este volumen sin verificar en la copia externa. Espera a que Captua termine de copiarlos.',
	offsite_err_listing:
		'Captua no pudo consultar la copia externa, así que no comprobó ni quitó ningún archivo. Intenta de nuevo más tarde.',
	offsite_err_no_read_remote:
		'Este equipo no está configurado para restaurar: necesita acceso de lectura a la copia externa. Pide a quien instaló el equipo que lo configure.',
	offsite_err_not_in_own_folder:
		'Algunos archivos de este volumen todavía no están en la carpeta propia del volumen, así que Captua no puede liberarlos ni restaurarlos. Captua los mueve allí al arrancar el equipo: reinicia el equipo y vuelve a intentarlo. Si después del reinicio Captua sigue sin poder liberarlos ni restaurarlos, avisa al administrador.',
	offsite_err_job_running:
		'Captua ya está liberando o restaurando archivos de este volumen. Espera a que termine.',
	offsite_err_records_not_sent:
		'Este volumen tiene registros que no se han enviado a revisión. Primero envíalos a revisión y después libera espacio.',
	offsite_err_drive_unavailable:
		'El disco configurado para los proyectos no está disponible. Conéctalo y actívalo, o vuelve al almacenamiento interno, y después intenta de nuevo.',
	offsite_err_drive_not_directory:
		'La ruta de almacenamiento configurada para los proyectos no es una carpeta. Activa el disco de nuevo, o vuelve al almacenamiento interno, y después intenta de nuevo.',
	offsite_err_drive_not_mounted:
		'La ruta de almacenamiento configurada para los proyectos no está en un disco conectado. Conecta y activa el disco, o vuelve al almacenamiento interno, y después intenta de nuevo.',
	offsite_err_plan: 'Captua no pudo revisar qué se puede liberar. Intenta de nuevo en un momento.',
	offsite_err_free: 'Captua no pudo empezar a liberar espacio. Intenta de nuevo en un momento.',
	offsite_err_restore:
		'Captua no pudo empezar a restaurar el volumen. Intenta de nuevo en un momento.',
	offsite_err_job_free:
		'Captua se detuvo antes de terminar de liberar espacio. Revisa la línea de la copia externa del volumen y vuelve a intentarlo.',
	offsite_err_job_restore:
		'Captua se detuvo antes de terminar de restaurar el volumen. Revisa la línea de la copia externa del volumen y vuelve a intentarlo.',
	offsite_err_job_lost:
		'Captua perdió el rastro de esta tarea, quizá por un reinicio. Revisa la línea de la copia externa del volumen antes de volver a intentarlo.',
	offsite_err_poll:
		'No fue posible comunicarse con Captua mientras trabajaba. Puede que siga trabajando: revisa la línea de la copia externa del volumen en unos minutos.',
	offsite_reason_no_preview_digest: (n: number): string =>
		n === 1
			? '1 vista previa todavía no tiene checksum SHA-256 registrado. Captua la conserva en la tarjeta porque ese checksum solo se puede calcular a partir del archivo en el equipo.'
			: `${formatCount(n, 'es')} vistas previas todavía no tienen checksum SHA-256 registrado. Captua las conserva en la tarjeta porque ese checksum solo se puede calcular a partir del archivo en el equipo.`,
	offsite_reason_not_in_bucket: (n: number): string =>
		n === 1
			? '1 archivo no está en la copia externa.'
			: `${formatCount(n, 'es')} archivos no están en la copia externa.`,
	offsite_reason_listed_without_sha1: (n: number): string =>
		n === 1
			? '1 archivo aparece en la copia externa sin checksum para compararlo.'
			: `${formatCount(n, 'es')} archivos aparecen en la copia externa sin checksum para compararlos.`,
	offsite_reason_bucket_sha1_differs: (n: number): string =>
		n === 1
			? 'En la copia externa, 1 archivo no coincide con el de la tarjeta.'
			: `En la copia externa, ${formatCount(n, 'es')} archivos no coinciden con los de la tarjeta.`,
	offsite_reason_local_file_missing: (n: number): string =>
		n === 1
			? '1 archivo no está en la tarjeta.'
			: `${formatCount(n, 'es')} archivos no están en la tarjeta.`,
	offsite_reason_local_file_unreadable: (n: number): string =>
		n === 1
			? 'Captua no pudo leer 1 archivo de la tarjeta.'
			: `Captua no pudo leer ${formatCount(n, 'es')} archivos de la tarjeta.`,
	offsite_reason_local_sha1_differs: (n: number): string =>
		n === 1
			? '1 archivo de la tarjeta ya no coincide con su copia externa.'
			: `${formatCount(n, 'es')} archivos de la tarjeta ya no coinciden con su copia externa.`,
	offsite_reason_changed: (n: number): string =>
		n === 1
			? '1 archivo se modificó o se eliminó mientras Captua trabajaba.'
			: `${formatCount(n, 'es')} archivos se modificaron o se eliminaron mientras Captua trabajaba.`,
	offsite_reason_records_not_sent: (n: number): string =>
		n === 1
			? '1 archivo es de un registro que estaba sin enviar a revisión cuando Captua iba a quitarlo de la tarjeta. Envía ese registro a revisión y después vuelve a liberar espacio.'
			: `${formatCount(n, 'es')} archivos son de registros que estaban sin enviar a revisión cuando Captua iba a quitarlos de la tarjeta. Envía esos registros a revisión y después vuelve a liberar espacio.`,
	offsite_reason_could_not_remove: (n: number): string =>
		n === 1
			? 'Captua no pudo quitar 1 archivo de la tarjeta.'
			: `Captua no pudo quitar ${formatCount(n, 'es')} archivos de la tarjeta.`,
	offsite_reason_outside_storage: (n: number): string =>
		n === 1
			? '1 archivo tiene una ruta fuera del almacenamiento del equipo.'
			: `${formatCount(n, 'es')} archivos tienen una ruta fuera del almacenamiento del equipo.`,
	offsite_reason_local_file_differs: (n: number): string =>
		n === 1
			? '1 archivo tiene el mismo nombre que otro, distinto, que ya está en la tarjeta; Captua no tocó el de la tarjeta.'
			: `${formatCount(n, 'es')} archivos tienen el mismo nombre que otros, distintos, que ya están en la tarjeta; Captua no tocó los de la tarjeta.`,
	offsite_reason_copy_failed: (n: number): string =>
		n === 1
			? 'Captua no pudo traer 1 archivo de la copia externa.'
			: `Captua no pudo traer ${formatCount(n, 'es')} archivos de la copia externa.`,
	offsite_reason_sha1_differs: (n: number): string =>
		n === 1
			? '1 archivo traído de la copia externa no coincidió con su checksum; Captua lo descartó.'
			: `${formatCount(n, 'es')} archivos traídos de la copia externa no coincidieron con su checksum; Captua los descartó.`,
	offsite_reason_could_not_write: (n: number): string =>
		n === 1
			? 'Captua no pudo escribir 1 archivo en la tarjeta.'
			: `Captua no pudo escribir ${formatCount(n, 'es')} archivos en la tarjeta.`,
	offsite_reason_other: (n: number): string =>
		n === 1
			? '1 archivo, por otro motivo.'
			: `${formatCount(n, 'es')} archivos, por otros motivos.`,

	// ── Cola: imported digitisation lists (0.2.0) ────────────────────────────
	queue_title: 'Cola de digitalización',
	queue_subtitle:
		'Los elementos de cada lista de digitalización importada, en el orden de la lista.',
	queue_import: 'Importar lista',
	queue_importing: 'Importando…',
	queue_import_file_label: 'Archivo de la lista de digitalización',
	queue_list_label: 'Lista',
	queue_list_option: (name: string, date: string) => `${name}, importada el ${date}`,
	queue_imported_at: (date: string) => `Importada el ${date}`,
	queue_empty:
		'Todavía no hay listas importadas. Importa una lista de digitalización para ver aquí sus elementos en orden.',
	queue_list_file_missing:
		'Captua no tiene una copia del archivo de esta lista, así que no puede mostrar sus elementos. Vuelve a importar el archivo para verlos.',
	queue_load_error: 'No se pudo cargar la cola.',
	queue_filter_label: 'Acción',
	queue_filter_all: 'Todas',
	queue_action_spot_recapture: 'Recaptura puntual',
	queue_action_full_rescan: 'Reescaneo completo',
	queue_action_full_digitisation: 'Digitalización completa',
	queue_action_complete: 'Completar digitalización',
	queue_next: 'Siguiente',
	queue_done: 'Terminado',
	queue_no_volume: 'Sin volumen en este equipo',
	queue_mark_done: 'Marcar como terminado',
	queue_unmark_done: 'Desmarcar',
	queue_done_by: (who: string, date: string) => `Marcado como terminado por ${who} el ${date}`,
	queue_done_by_who: (who: string) => `Marcado como terminado por ${who}`,
	queue_done_on: (date: string) => `Marcado como terminado el ${date}`,
	queue_done_marked: 'Marcado como terminado',
	queue_done_approved: 'Todos los registros están aprobados.',
	queue_mark_error: 'Captua no pudo guardar el cambio en este elemento.',
	queue_mark_error_busy: 'Captua no pudo guardar el cambio en este momento. Intenta de nuevo.',
	queue_refresh_error: 'No se pudo volver a cargar la cola: puede que lo que ves no esté al día.',
	queue_next_hidden: 'El siguiente elemento no aparece con este filtro.',
	queue_order_label: (n: number) => `Orden ${formatCount(n, 'es')}`,
	// Import report
	queue_report_title: (name: string) => `Lista importada: ${name}`,
	queue_report_created: (n: number) =>
		n === 1 ? 'Captua creó 1 volumen.' : `Captua creó ${formatCount(n, 'es')} volúmenes.`,
	queue_report_skipped: (n: number) =>
		n === 1 ? 'Captua omitió 1 elemento.' : `Captua omitió ${formatCount(n, 'es')} elementos.`,
	queue_report_project_created: (name: string) => `Captua creó el proyecto ${name}.`,
	queue_report_list_not_stored:
		'Captua importó la lista, pero no pudo guardar una copia del archivo, así que no puede mostrarla en la cola.',
	queue_report_item: (position: number, code: string | null) =>
		code
			? `Elemento ${formatCount(position, 'es')} (${code})`
			: `Elemento ${formatCount(position, 'es')}`,
	// Why an item was skipped, one per reason code in app/core/list_import.py.
	queue_reason_item_not_an_object: 'El elemento no es un objeto JSON.',
	queue_reason_missing_reference_code: 'El elemento no tiene código de referencia.',
	queue_reason_invalid_reference_code: 'El código de referencia no es texto o es demasiado largo.',
	queue_reason_reference_code_padded: 'El código de referencia empieza o termina con espacios.',
	queue_reason_reference_code_duplicated_in_list:
		'Un elemento anterior de esta lista tiene el mismo código de referencia.',
	queue_reason_missing_filename_stem: 'El elemento no tiene raíz.',
	queue_reason_filename_stem_not_a_slug:
		'La raíz solo puede tener minúsculas sin tildes ni eñe (a–z) y números, separados por guiones sencillos.',
	queue_reason_filename_stem_too_long: 'La raíz es demasiado larga.',
	queue_reason_filename_stem_differs_from_reference_code:
		'La raíz no coincide con el código de referencia.',
	queue_reason_filename_stem_duplicated_in_list:
		'Un elemento anterior de esta lista tiene la misma raíz.',
	queue_reason_missing_title: 'El elemento no tiene título.',
	queue_reason_invalid_title: 'El título no es texto o es demasiado largo.',
	queue_reason_invalid_dates: 'Las fechas no están en el formato AAAA-MM-DD.',
	queue_reason_end_date_before_start: 'La fecha de fin es anterior a la fecha de inicio.',
	queue_reason_invalid_sequence: 'El número de orden no es un entero válido.',
	queue_reason_reference_code_on_unit:
		'Ya hay un volumen con este código de referencia en este equipo.',
	queue_reason_filename_stem_on_unit: 'Ya hay un volumen con esta raíz en este equipo.',
	queue_reason_refused_by_database: 'La base de datos rechazó el volumen.',
	queue_reason_filename_stem_is_project_directory:
		'La raíz coincide con el nombre de la carpeta de un proyecto de este equipo.',
	queue_reason_filename_stem_directory_occupied:
		'En este equipo ya hay archivos en una carpeta con el nombre de esta raíz, y Captua nunca mezcla los archivos de dos volúmenes.',
	queue_reason_filename_stem_held_offsite:
		'En la copia externa ya hay imágenes con esta raíz, así que Captua no puede asignársela a un volumen nuevo.',
	queue_reason_mode_changed:
		'Alguien cambió el modo del equipo durante la importación, así que Captua no creó este volumen.',
	queue_reason_unknown: (code: string) => `Captua no creó este volumen (${code}).`,
	// Why the whole file was refused, by the response's HTTP status.
	queue_import_err_unreadable: 'Captua no pudo leer el archivo.',
	queue_import_err_needs_admin:
		'No hay un proyecto con el nombre de esta lista. Al importarla, Captua crearía uno, y solo un administrador puede hacerlo.',
	queue_import_err_list_reused:
		'Captua no importó esta lista: ya se importó otra con el mismo identificador desde un archivo distinto, o Captua no pudo comprobar la importación anterior.',
	queue_import_err_too_large: 'El archivo pesa más de 10 MB.',
	queue_import_err_refused:
		'El archivo no es una lista de digitalización que Captua pueda importar.',
	queue_import_err_busy: 'Captua no pudo importar la lista en este momento. Intenta de nuevo.',
	queue_import_err_other: 'Captua no pudo importar la lista.',
	// ── The Fisqua queue in Cola (contract 1.7) ──────────────────────────────
	queue_fisqua_name: (name: string) => `Cola de Fisqua: ${name}`,
	queue_fisqua_option: (name: string, date: string) =>
		`Cola de Fisqua: ${name}, actualizada el ${date}`,
	queue_updated_at: (date: string) => `Actualizada el ${date}`,
	queue_assignee: (who: string) => `Asignado a ${who}`,
	queue_unassigned: 'Sin asignar',
	queue_assignee_filter_label: 'Asignación',
	queue_assignee_mine: 'Míos',
	queue_assignee_everyone: 'Todos',
	queue_assignee_empty: 'Con este filtro no aparece ningún elemento de la cola.',
	queue_operator_empty: 'En la cola no hay elementos asignados a ti ni sin asignar.',
	queue_items_empty: 'En la cola no hay elementos que mostrar.',
	queue_retake_record: (id: number) => `Registro #${id}`,
	queue_mark_conflict:
		'Este elemento se modificó en la cola de Fisqua. Captua volvió a cargar la cola: revisa el elemento e intenta de nuevo.',
	q_to_retake: (n: number) =>
		n === 1 ? '1 registro por recapturar' : `${formatCount(n, 'es')} registros por recapturar`,

	// ── Por recapturar: rejected records waiting for a retake (0.2.0) ──────────
	retakes_title: 'Por recapturar',
	retakes_subtitle:
		'Los pares de páginas que hay que capturar de nuevo o por primera vez, en el orden de cada volumen.',
	retakes_empty: 'No hay registros por recapturar.',
	retakes_load_error: 'No se pudo cargar la lista de registros por recapturar.',
	retakes_retake: 'Volver a capturar',
	retakes_sequence: (n: number) => `Secuencia ${formatCount(n, 'es')}`,
	retakes_rejected_by: (who: string, date: string) => `Rechazado por ${who} el ${date}`,
	retakes_rejected_on: (date: string) => `Rechazado el ${date}`,
	retakes_no_reason: 'No quedó registrado el motivo de este rechazo.',
	retakes_comment_label: 'Nota',
	retakes_no_volume: 'Este registro no está en ningún volumen.',
	retakes_filter_volume_label: 'Volumen',
	retakes_filter_all_volumes: 'Todos los volúmenes',
	retakes_filter_empty: 'Este volumen no tiene registros por recapturar.',
	// ── An opening with a page never photographed (0.3.2) ───────────────────
	missing_page: 'Esta página no se capturó',
	missing_page_reason: 'Falta una página: vuelve a capturar el par completo',
	// ── Openings and pages never captured: placeholders (NEH-317) ───────────
	// A function that takes a folio `f` or a capture number `img` uses the
	// approved text when it is given; while the app has neither (null), the
	// variant without it.
	pill_opening_missing: 'Par de páginas sin capturar',
	pill_page_missing: 'Página sin capturar',
	pill_closed: 'Cerrado',
	// The legend under the grid.
	legend_title: 'Leyenda',
	legend_rejected: 'Rechazado en la revisión: tiene imágenes y hay que capturarlo de nuevo',
	legend_never: 'Sin capturar: nunca se capturó una página o el par de páginas completo',
	legend_closed: 'Cerrado: tiene un motivo anotado y ya no hay que recapturarlo',
	toolbar_mark_missing: 'Marcar un par de páginas que falta',
	hover_missing_here: 'Aquí falta un par de páginas',
	mark_pick_hint: 'Elige el registro que va justo antes del par de páginas que falta.',
	mark_title: 'Marcar un par de páginas que falta',
	mark_body: (n: number, f: string | null) =>
		f
			? `El par que falta va después del registro ${formatCount(n, 'es')}, que termina en el folio ${f}. Captua pone ahí un par de páginas vacío y lo agrega a la lista Por recapturar.`
			: `El par que falta va después del registro ${formatCount(n, 'es')}. Captua pone ahí un par de páginas vacío y lo agrega a la lista Por recapturar.`,
	mark_count_legend: '¿Cuántos pares de páginas faltan?',
	mark_count_unknown: 'No se sabe: quien capture lo verá con el volumen abierto',
	mark_count_one: 'Uno',
	mark_count_more: 'Más de uno',
	mark_count_number_aria: 'Número de pares de páginas',
	mark_expected: 'Qué debería haber (opcional)',
	mark_note: 'Nota para quien captura',
	mark_cancel: 'Cancelar',
	mark_submit: 'Marcar como faltante',
	mark_error: 'No se pudo marcar el par de páginas que falta. Intenta de nuevo.',
	cap_title: (f: string | null, n: number) =>
		f
			? `Falta un par de páginas después del folio ${f}`
			: `Falta un par de páginas después del registro ${formatCount(n, 'es')}`,
	cap_where: 'Dónde va',
	cap_from_review: 'Marcado en la revisión de Fisqua',
	cap_after: 'Después de capturar',
	cap_another_q: (f: string | null) =>
		f
			? `Quedó capturado. ¿Falta otro par de páginas antes del folio ${f}?`
			: 'Quedó capturado. ¿Falta otro par de páginas aquí?',
	cap_another: 'Capturar otro aquí',
	cap_last: 'Ese era el último',
	cap_order_note: (n: number, img: string | null) =>
		img
			? `El orden y los nombres de archivo son independientes. Este par va después del registro ${formatCount(n, 'es')}; sus archivos llevan el siguiente número de captura del volumen, ${img}.`
			: `El orden y los nombres de archivo son independientes. Este par va después del registro ${formatCount(n, 'es')}; sus archivos llevan el siguiente número de captura del volumen.`,
	// The records could not be read again after a capture into a placeholder.
	cap_refresh_error:
		'El par de páginas quedó capturado, pero no se pudo actualizar la lista de registros del volumen. Intenta de nuevo para ver dónde va el siguiente.',
	cap_nothing_link: 'Aquí no hay ningún par de páginas que capturar',
	close_title: 'Aquí no hay nada que capturar',
	close_body: (f: string | null) =>
		f
			? `Al cerrarlo, el par de páginas vacío que va después del folio ${f} queda en el volumen con tu motivo, para que quienes revisan sepan qué comprobaste.`
			: 'Al cerrarlo, el par de páginas vacío queda en el volumen con tu motivo, para que quienes revisan sepan qué comprobaste.',
	close_legend: '¿Qué encontraste?',
	close_reason_skip: 'La foliación salta un número; no falta ninguna hoja',
	close_reason_leaf_missing: 'Al volumen le falta esa hoja',
	close_reason_elsewhere: 'Estas páginas ya están capturadas en otra parte del volumen',
	close_reason_other: 'Otra cosa',
	close_details: 'Detalles',
	close_back: 'Volver a la captura',
	close_submit: 'Cerrar el par de páginas',
	close_after_note:
		'Un par de páginas cerrado ya no cuenta como recaptura, así que no impide enviar el volumen a revisión. Cuando envíes el volumen, ese par va con él a Fisqua, junto con el motivo.',
	// The note "other" needs, and the refusals of POST /records/{id}/close-missing.
	close_note_required: 'Si eliges "Otra cosa", escribe los detalles.',
	close_err_not_missing: 'A este registro no le falta nada, así que no hay nada que cerrar.',
	close_err_already_closed: 'Este par de páginas ya estaba cerrado.',
	close_err_failed: 'No se pudo cerrar el par de páginas. Intenta de nuevo.',
	// The close dialog for a record missing one page.
	close_page_title: 'Aquí no hay ninguna página que capturar',
	close_page_body:
		'Al cerrarla, la página que falta queda registrada en el volumen con tu motivo, para que quienes revisan sepan qué comprobaste.',
	close_page_reason_elsewhere: 'Esta página ya está capturada en otra parte del volumen',
	close_page_submit: 'Cerrar la página',
	close_page_after_note:
		'Una página cerrada ya no cuenta como recaptura, así que no impide enviar el volumen a revisión. Cuando envíes el volumen, esa página va con él a Fisqua, junto con el motivo.',
	close_page_err_already_closed: 'Esta página ya estaba cerrada.',
	close_page_err_failed: 'No se pudo cerrar la página. Intenta de nuevo.',
	retakes_no_opening: 'Aquí no hay ningún par de páginas',
	retakes_no_page: 'Aquí no hay ninguna página',
	retakes_capture: 'Capturar',
	retakes_page_missing_row: (side: 'left' | 'right') =>
		`Nunca se fotografió la página ${side === 'left' ? 'par/verso' : 'impar/recto'}. Vuelve a capturar el par de páginas completo con las dos cámaras: Captua reemplaza la captura anterior por la nueva.`,
	// A volume's count under its heading in Por recapturar.
	retakes_volume_pending: (n: number) =>
		n === 1 ? '1 pendiente' : `${formatCount(n, 'es')} pendientes`,
	// ── Capture instruction band on the capture screen (0.2.0) ──────────────
	lv_instruction_label: 'Instrucción de la lista',
	lv_instruction_show_all: 'Mostrar todo',
	lv_instruction_show_less: 'Mostrar menos',

	// ── The recapture turn (0.2.0) ──────────────────────────────────────────
	// A singular count is written as a word (un, una); plurals keep the figure.
	// Resumen band and "Volúmenes con recapturas".
	retake_band_title: (n: number, v: number) =>
		`${n === 1 ? 'Un par de páginas' : `${formatCount(n, 'es')} pares de páginas`} por recapturar en ${v === 1 ? 'un volumen' : `${formatCount(v, 'es')} volúmenes`}`,
	retake_band_body:
		'Se rechazaron en la revisión o no se capturaron completos. Termina las recapturas de un volumen antes de empezar uno nuevo.',
	retake_band_most: (name: string, n: number) =>
		`Con más pendientes: ${name} (${formatCount(n, 'es')}).`,
	retake_band_cta: 'Empezar recapturas',
	retake_vols_title: 'Volúmenes con recapturas',
	retake_pending_of: (p: number, t: number) =>
		`${formatCount(p, 'es')} de ${formatCount(t, 'es')} pendientes`,
	retake_cta: 'Recapturar',
	// Cola.
	// Cola's sections (0.3.1), numbered by the sections shown.
	section_progress_title: (n: number) => `${ordinalEs(n)}: termina lo que está en curso`,
	section_progress_sub: 'Volúmenes que ya se empezaron a capturar en este equipo.',
	section_rework_title: (n: number) => `${ordinalEs(n)}: recapturas y reescaneos`,
	section_rework_sub:
		'Volúmenes con pares de páginas por recapturar y, después, los que hay que volver a digitalizar completos.',
	section_new_title: (n: number) => `${ordinalEs(n)}: nuevos materiales`,
	section_new_sub: 'Volúmenes que nunca se han digitalizado.',
	q_new_locked:
		'Para empezar un volumen nuevo, primero hay que terminar las recapturas de un volumen.',
	turn_recap_title: 'Turno de recapturas',
	turn_recap_body: 'Termina las recapturas de un volumen y podrás empezar uno nuevo.',
	turn_new_title: 'Turno de volumen nuevo',
	turn_new_body: (name: string) =>
		`Ya se terminaron las recapturas del volumen ${name}. Puedes empezar un volumen nuevo.`,
	// The volume page.
	vol_band_title: (n: number) =>
		n === 1
			? 'Un par de páginas por recapturar'
			: `${formatCount(n, 'es')} pares de páginas por recapturar`,
	vol_band_cta: 'Recapturar ahora',
	vol_handover_disabled: (n: number) =>
		n === 1 ? 'Falta una recaptura' : `Faltan ${formatCount(n, 'es')} recapturas`,
	vol_handover_hint: 'Podrás enviar el volumen a revisión cuando termines las recapturas.',
	// The capture screen: the block, the unlock band and the guided retake.
	block_title: 'Primero, termina las recapturas de un volumen',
	block_body:
		'Mientras en este equipo haya recapturas pendientes, para empezar un volumen nuevo hay que terminar antes las recapturas de un volumen. Ahora toca recapturar.',
	block_next: (name: string, n: number) =>
		`Siguiente en la cola: ${name}, con ${n === 1 ? 'un par de páginas' : `${formatCount(n, 'es')} pares de páginas`} por recapturar.`,
	block_cta: (name: string) => `Recapturar ${name}`,
	block_back: 'Volver a la cola',
	block_admin: 'Capturar de todos modos (administrador)',
	unlock_title: 'Puedes empezar este volumen',
	unlock_body: (name: string) =>
		`Ya se terminaron las recapturas del volumen ${name}. Una vez empieces este volumen, puedes capturarlo sin límite; el siguiente turno será de recapturas.`,
	unlock_cta: 'Empezar a capturar',
	guide_header: (k: number, n: number, name: string) =>
		`Recaptura ${formatCount(k, 'es')} de ${formatCount(n, 'es')} · ${name}`,
	guide_skip: 'Saltar por ahora',
	guide_next: (f: string) => `Siguiente: folios ${f}`,
	// `turnNew`: the turn is now `new`.
	guide_done: (turnNew: boolean): string =>
		turnNew
			? 'Terminaste las recapturas de este volumen. Ya puedes empezar un volumen nuevo.'
			: 'Terminaste las recapturas de este volumen.',
	guide_done_queue: 'Ir a la cola',
	guide_done_more: 'Recapturar otro volumen',
	err_recapture_turn:
		'No se pudo empezar el volumen: es turno de recapturas. Termina las recapturas de un volumen e intenta de nuevo.',
	err_recaptures_pending: (n: number) =>
		`No se pudo enviar el volumen a revisión: ${n === 1 ? 'falta una recaptura' : `faltan ${formatCount(n, 'es')} recapturas`}.`,
	vol_excluded_count: (n: number) => (n === 1 ? '1 excluido' : `${formatCount(n, 'es')} excluidos`),
	err_upload_excluded: 'Fisqua excluyó este registro, así que no se le pueden agregar imágenes.',
	err_delete_excluded:
		'Fisqua excluyó este registro, así que solo un administrador puede eliminarlo.',

	// ── The unit's mode and projects setting (NEH-311, NEH-313) ─────────────
	// The three mode labels are shared with Fisqua.
	unit_mode_offline: 'Solo en el escáner',
	unit_mode_backup: 'Solo copia externa',
	unit_mode_fisqua: 'Fisqua',
	unit_section_title: 'Este equipo',
	unit_section_desc:
		'Aquí están el modo, la versión de Captua, la zona horaria y el tipo de cámara de este equipo.',
	unit_mode_card_desc:
		'Define qué envía Captua fuera de este equipo y de dónde vienen los volúmenes. Cambiar el modo no mueve ningún volumen ni registro.',
	// ── Este equipo: versión, zona horaria, tipo de cámara (NEH-347) ───────
	this_unit_version: 'Versión de Captua',
	this_unit_version_unknown: 'No disponible',
	this_unit_tz_label: 'Zona horaria',
	this_unit_tz_desc:
		'Captua usa esta zona horaria para las fechas y horas de la pantalla del propio equipo. La zona se conserva cuando se actualiza Captua.',
	this_unit_tz_unknown: 'No disponible',
	this_unit_tz_save: 'Guardar la zona horaria',
	this_unit_tz_saved: 'Zona horaria guardada.',
	this_unit_tz_err_unknown: 'Captua no reconoce esa zona horaria. Elige una de la lista.',
	this_unit_tz_err_unavailable:
		'Este equipo tiene una versión de Captua que no permite cambiar la zona horaria. Actualiza Captua y vuelve a intentarlo.',
	this_unit_tz_err_failed: 'No se pudo cambiar la zona horaria. Vuelve a intentarlo.',
	this_unit_camera_kind: 'Tipo de cámara',
	this_unit_camera_kind_unknown: 'No disponible',
	this_unit_camera_kind_link: 'Cámbialo en Configuración › Cámaras',
	unit_mode_legend: 'Modo',
	unit_mode_offline_desc:
		'Captua guarda las imágenes y el catálogo solo en este equipo. Los volúmenes se crean aquí.',
	unit_mode_backup_desc:
		'Captua guarda una copia externa de las imágenes y del catálogo. Los volúmenes se crean en este equipo.',
	unit_mode_fisqua_desc:
		'Los volúmenes vienen de la cola de Fisqua. Por el enlace con Fisqua, Captua envía los volúmenes a revisión, consulta en qué estado están y recibe los resultados de la revisión. Los operarios no pueden crear volúmenes; un administrador sí, y Captua deja constancia de cada cambio.',
	unit_current: 'Modo actual',
	unit_mode_set_by: (name: string, date: string) => `Lo eligió ${name} el ${date}.`,
	unit_mode_set_by_unit: (date: string) =>
		`Captua lo eligió al arrancar el equipo por primera vez, el ${date}.`,
	unit_mode_set_before:
		'Se eligió con una versión de Captua anterior a la 0.4.0, que no dejaba constancia de quién lo elegía ni de cuándo.',
	unit_projects_title: 'Proyectos',
	unit_projects_desc:
		'Disponible únicamente en el modo "Solo en el escáner". Si no usas proyectos, todos los volúmenes se muestran en una sola lista.',
	unit_projects_toggle: 'Usar proyectos',
	unit_try_again: 'Reintentar',
	unit_leave_fisqua_title: 'Salir del modo Fisqua',
	unit_leave_fisqua_body:
		'Captua conserva en el equipo los envíos a revisión pendientes para Fisqua, y los envía si un administrador vuelve a poner el equipo en modo Fisqua. No se borra nada.',
	unit_leave_fisqua_confirm: (label: string) => `Cambiar a "${label}"`,
	unit_refused_title: (target: string, current: string) =>
		`No se pudo cambiar el equipo al modo ${target}. Sigue en el modo ${current}.`,
	// One line per problem of a refused switch (the 409 of PUT /system/unit).
	unit_problem_offsite_not_configured:
		'La copia externa de las imágenes no está configurada en este equipo. Se configura al instalar el equipo.',
	unit_problem_catalogue_dump_not_configured:
		'La copia externa del catálogo no está configurada o no tiene clave de cifrado. Se configura al instalar el equipo.',
	unit_problem_fisqua_not_configured:
		'El enlace con Fisqua no está configurado en este equipo. Se configura al instalar el equipo.',
	unit_problem_fisqua_unreachable:
		'Captua no pudo comunicarse con Fisqua. Revisa la conexión del equipo e intenta de nuevo.',
	unit_problem_offsite_held:
		'Mientras la copia externa esté en pausa en este equipo, Captua no puede enviar nada a Fisqua.',
	unit_problem_mode_changed:
		'Alguien más cambió la configuración del equipo mientras tanto. Captua volvió a cargarla: revisa el modo e intenta de nuevo.',
	unit_problem_other: 'Captua no pudo cambiar el modo por un motivo que no reconoce.',
	// Leaving "Solo en el escáner" with volumes Captua keeps on the unit (NEH-320).
	unit_problem_kept_volumes_decision:
		'Captua guarda solo en este equipo los volúmenes creados en el modo "Solo en el escáner". Elige si Captua los incluye o los sigue guardando aquí.',
	unit_kept_title: 'Volúmenes que Captua guarda solo en este equipo',
	unit_kept_body: (label: string) =>
		`Captua guarda solo en este equipo estos volúmenes, creados en el modo "Solo en el escáner". Elige si Captua los incluye en el modo "${label}" o los sigue guardando aquí.`,
	unit_kept_catalogue:
		'Si eliges seguir guardándolos aquí, Captua copia sus registros con el catálogo y guarda sus imágenes solo en este equipo.',
	unit_kept_files: (n: number) => (n === 1 ? '1 archivo' : `${formatCount(n, 'es')} archivos`),
	unit_kept_include: 'Incluirlos',
	unit_kept_keep: 'Seguir guardándolos aquí',
	unit_err_save: 'Captua no pudo guardar el modo del equipo. Intenta de nuevo.',
	unit_err_load: 'Captua no pudo leer el modo del equipo.',
	// Volúmenes: every volume in one list while projects are hidden.
	nav_volumes: 'Volúmenes',
	vols_count: (n: number) => (n === 1 ? '1 volumen' : `${formatCount(n, 'es')} volúmenes`),
	vols_search_label: 'Buscar',
	vols_search_placeholder: 'Título, raíz o código de referencia',
	vols_stage_label: 'Etapa',
	vols_stage_all: 'Todas las etapas',
	vols_col_stem: 'Raíz',
	vols_empty: 'No hay volúmenes en este equipo.',
	vols_load_error: 'Captua no pudo cargar los volúmenes.',
	col_back_to_volumes: 'Volver a Volúmenes',
	// The volume form in Fisqua mode.
	pd_field_stem_fisqua: 'RAÍZ (CÓDIGO DE REFERENCIA DE FISQUA)',
	pd_fisqua_admin_note:
		'El equipo está en modo Fisqua, así que los volúmenes suelen venir de la cola de Fisqua. La raíz tiene que ser un código de referencia que exista en Fisqua: Captua lo comprueba al guardar y deja constancia del cambio.',
	pd_fisqua_codes_readonly:
		'El equipo está en modo Fisqua: la raíz viene de Fisqua y solo un administrador puede cambiarla.',
	pd_err_unknown_reference_code: (code: string) =>
		`Fisqua no tiene ninguna descripción con el código ${code}. Revisa el código en Fisqua.`,
	pd_err_stem_required_fisqua:
		'En modo Fisqua, la raíz de un volumen es su código de referencia en Fisqua, así que no puede quedar vacía.',
	pd_fisqua_unreachable_title: 'Captua no pudo comunicarse con Fisqua para comprobar el código',
	pd_fisqua_no_lookup_title:
		'El Fisqua conectado a este equipo no permite comprobar códigos de referencia',
	pd_fisqua_list_instead:
		'Por ahora no se puede guardar el volumen. En su lugar, puedes exportar de Fisqua una lista de digitalización e importarla en Cola.',
	pd_err_volumes_from_fisqua:
		'En modo Fisqua, los volúmenes vienen de la cola de Fisqua. Solo un administrador puede crear un volumen o cambiar su raíz o su código de referencia.',
	// The new-volume form's search of Fisqua's descriptions (NEH-321).
	pd_search_list_label: 'Descripciones de Fisqua',
	pd_search_searching: 'Captua está buscando en Fisqua…',
	pd_search_none: 'Fisqua no tiene ninguna descripción que coincida con lo que escribiste.',
	pd_search_count: (n: number) =>
		n === 1 ? '1 descripción' : `${formatCount(n, 'es')} descripciones`,
	pd_search_unavailable:
		'Captua no puede buscar en Fisqua en este momento. De todos modos, puedes escribir el código de referencia completo.',
	pd_stem_search_help:
		'Escribe al menos 3 caracteres del código de referencia o del título y elige la descripción de Fisqua que corresponda.',
	// Fisqua's description levels (ISAD(G)), with Fisqua's own Spanish labels.
	pd_level_fonds: 'Fondo',
	pd_level_subfonds: 'Subfondo',
	pd_level_series: 'Serie',
	pd_level_subseries: 'Subserie',
	pd_level_file: 'Unidad documental compuesta',
	pd_level_item: 'Unidad documental simple',
	pd_level_collection: 'Colección',
	pd_level_section: 'Sección',
	pd_level_volume: 'Volumen',
	// Cola.
	queue_unit_mode: (label: string) => `Modo del equipo: ${label}`,
	queue_fisqua_volumes_line:
		'Los volúmenes vienen de la cola de Fisqua. Para agregar un volumen, pide que lo incluyan en la cola de Fisqua.',
	queue_import_err_volumes_from_fisqua:
		'En modo Fisqua, solo un administrador puede importar una lista: los volúmenes vienen de la cola de Fisqua.',

	// ── Settings → Testing: the testing space (NEH-391) ──
	config_section_testing: 'Pruebas',
	testing_desc:
		'El espacio de pruebas es una cuenta compartida para practicar y hacer ensayos. Sus proyectos y volúmenes se quedan en este equipo y nunca se envían a Fisqua ni a la copia externa. Los volúmenes de pruebas se eliminan cuando vence el plazo que defines aquí.',
	testing_state_label: 'Estado',
	testing_state_on: 'Activado',
	testing_state_off: 'Desactivado',
	testing_account_label: 'Cuenta de pruebas',
	testing_account_none: 'Todavía no hay una cuenta de pruebas',
	testing_counts: (projects: number, volumes: number): string =>
		`${formatCount(projects, 'es')} ${projects === 1 ? 'proyecto' : 'proyectos'} y ${formatCount(volumes, 'es')} ${volumes === 1 ? 'volumen' : 'volúmenes'} de pruebas`,
	testing_username_label: 'Usuario',
	testing_password_label: 'Contraseña',
	testing_expiry_label:
		'Días sin capturas nuevas antes de que Captua elimine un volumen de pruebas',
	testing_expiry_hint: 'Un número entero de 1 a 365.',
	testing_switch_on: 'Activar',
	testing_switch_off: 'Desactivar',
	testing_off_confirm_text:
		'La cuenta de pruebas ya no podrá iniciar sesión y se cerrarán todas las sesiones abiertas con ella. Sus proyectos y volúmenes se conservan hasta que venza el plazo.',
	testing_off_confirm: 'Desactivar el espacio de pruebas',
	testing_term_save: 'Guardar plazo',
	testing_new_username_label: 'Usuario nuevo',
	testing_rename: 'Cambiar nombre de usuario',
	testing_new_password_label: 'Contraseña nueva',
	testing_password_set: 'Guardar contraseña nueva',
	testing_password_signout:
		'Al cambiar la contraseña, se cierra la sesión de quienes estén usando la cuenta de pruebas.',
	testing_saved: 'Se guardó el cambio.',
	testing_err_username: 'Escribe un nombre de usuario de 1 a 150 caracteres.',
	testing_err_password_empty: 'Escribe una contraseña.',
	testing_err_days: 'Escribe un número entero de días de 1 a 365.',
	testing_err_account_required:
		'Escribe un nombre de usuario y una contraseña para crear la cuenta de pruebas.',
	testing_err_space_off: 'El espacio de pruebas está desactivado. Actívalo primero.',
	testing_err_username_taken: 'Ese nombre de usuario ya está en uso. Elige otro.',
	testing_err_account_exists: 'La cuenta de pruebas ya existe.',
	testing_err_no_account: 'Todavía no hay una cuenta de pruebas.',
	testing_err_password_invalid:
		'Esa contraseña tiene caracteres que no se pueden guardar. Elige otra.',
	testing_err_generic: 'No se pudo guardar el cambio. Intenta de nuevo.',
	testing_err_load:
		'Captua no pudo cargar el espacio de pruebas. Recarga la página para intentar de nuevo.',

	// ── The testing account's own screens (NEH-391) ──
	testing_expires_on: (date: string): string => `Captua eliminará este volumen el ${date}.`,
	testing_expires_due:
		'Captua eliminará este volumen en la próxima limpieza, en menos de una hora.',
	testing_err_reserve:
		'No queda suficiente espacio libre para capturar en los volúmenes de pruebas: lo que queda se reserva para el trabajo real.',
	testing_err_project_directory_taken:
		'Ya hay un proyecto con este nombre o con uno que solo cambia en mayúsculas, tildes o signos de puntuación. Elige otro nombre.',
	testing_err_project_name_invalid:
		'Ese nombre no se puede usar. Elige uno más corto, con al menos una letra o un número.',
	testing_err_volume_codes:
		'Con la cuenta de pruebas no se pueden asignar la raíz ni el código de referencia de un volumen.',
	testing_err_not_found:
		'Esto no está en el espacio de pruebas o ya no existe. Captua elimina los volúmenes de pruebas cuando vence su plazo.',
	testing_err_other: 'Captua no pudo hacerlo. Intenta de nuevo.',
	testing_err_project_not_empty:
		'Este proyecto todavía tiene volúmenes. Muévelos o elimínalos primero y después elimina el proyecto.',
	testing_err_project_files_held:
		'Captua todavía guarda en este proyecto archivos que pertenecen a otros registros. Avisa al administrador: tiene que mover esos registros.',
	testing_err_project_storage:
		'En este momento Captua no puede leer uno de los discos donde guarda los archivos de pruebas. Avisa al administrador: tiene que revisar el disco.',
	testing_err_volume_busy:
		'Captua no pudo eliminar el volumen: está ocupado o Captua no puede leer sus archivos. Intenta de nuevo más tarde.',
	testing_delete_volume_confirm:
		'Captua va a eliminar este volumen, con sus registros y sus imágenes. Esta acción no se puede deshacer.',
	testing_download_pictures: 'Descargar imágenes',
	testing_cameras_not_set_up:
		'Las cámaras todavía no están configuradas, así que no se puede capturar. Avisa al administrador: tiene que configurarlas.',
	testing_overview_title: 'Espacio de pruebas',
	testing_overview_body:
		'Aquí puedes practicar: crea proyectos y volúmenes, captura en ellos y descarga las imágenes. Todo se queda en este equipo, y Captua elimina cada volumen de pruebas cuando se cumple un número fijo de días desde su última captura.',
	testing_overview_go: 'Ir a Proyectos',
	testing_reserve_label: 'Espacio libre reservado para el trabajo real, en GB',
	testing_reserve_hint:
		'Un número entero de 1 a 10000. Cuando el espacio libre baja de esa cifra, no se puede capturar en los volúmenes de pruebas.',
	testing_reserve_free: (gb: string): string => `Libre ahora: ${gb} GB`,
	testing_reserve_free_unknown: 'Captua no pudo leer el espacio libre.',
	testing_reserve_save: 'Guardar reserva',
	testing_err_reserve_value: 'Escribe un número entero de GB de 1 a 10000.',
	testing_clear: 'Vaciar el espacio de pruebas',
	testing_clear_confirm_text:
		'Captua va a eliminar ahora mismo todos los proyectos y volúmenes de pruebas, con sus imágenes. La cuenta de pruebas y esta configuración se conservan. Esta acción no se puede deshacer.',
	testing_clear_confirm: 'Vaciar ahora',
	testing_cleared: (projects: number, volumes: number): string =>
		`Captua eliminó ${formatCount(projects, 'es')} ${projects === 1 ? 'proyecto' : 'proyectos'} y ${formatCount(volumes, 'es')} ${volumes === 1 ? 'volumen' : 'volúmenes'}.`,
	testing_cleared_skipped: (n: number): string =>
		n === 1
			? `Captua no eliminó ${formatCount(n, 'es')} volumen porque se estaba capturando en él.`
			: `Captua no eliminó ${formatCount(n, 'es')} volúmenes porque se estaba capturando en ellos.`,
	testing_format_jpeg: 'Solo JPEG',
	testing_format_raw: 'RAW y JPEG',
	testing_format_note:
		'Los archivos RAW pesan mucho más, así que el espacio del equipo se llena más rápido.',
	testing_format_applies: 'El cambio solo se aplica a las capturas que se hagan después.',
	testing_format_current: (format: string): string => `Formato de captura: ${format}`,
	testing_err_capture_format_unavailable: 'Las cámaras de este equipo no ofrecen este formato.',
	testing_err_clear: 'Captua no pudo vaciar el espacio de pruebas. Intenta de nuevo.',
	testing_err_purge_running:
		'En este momento Captua está eliminando los volúmenes de pruebas cuyo plazo venció. Intenta de nuevo en unos minutos.',

	// ── Copy a testing volume's pictures to a USB drive (NEH-391) ──
	testing_usb_copy: 'Copiar a una memoria USB',
	testing_usb_start: 'Copiar',
	testing_usb_loading: 'Buscando memorias USB…',
	testing_usb_refresh: 'Actualizar',
	testing_usb_none:
		'No hay ninguna memoria USB conectada. Conecta una con formato FAT32 o exFAT y presiona "Actualizar".',
	testing_usb_list_label: 'Memorias USB',
	testing_usb_drive: (name: string, size: string, fileSystem: string): string =>
		`${name}, ${size}, ${fileSystem}`,
	testing_usb_err_list:
		'Captua no pudo buscar las memorias USB. Presiona "Actualizar" para intentar de nuevo.',
	testing_usb_starting: 'Iniciando la copia…',
	testing_usb_files: (done: number, total: number): string =>
		`${formatCount(done, 'es')} de ${formatCount(total, 'es')} archivos copiados`,
	testing_usb_bytes: (done: string, total: string): string => `${done} de ${total}`,
	testing_usb_progress_label: 'Avance de la copia',
	testing_usb_close_note: 'Captua sigue copiando aunque cierres esta ventana.',
	testing_usb_done: (folder: string): string =>
		`Captua copió las imágenes en la carpeta ${folder} de la memoria USB.`,
	testing_usb_safe: 'Ya puedes sacar la memoria USB.',
	testing_usb_err_not_eligible:
		'Captua no puede copiar a esta memoria. Tiene que ser una memoria USB con formato FAT32 o exFAT. Presiona "Actualizar" y elige de nuevo.',
	testing_usb_err_copy_busy:
		'Captua ya está copiando a una memoria USB. Espera a que termine esa copia y vuelve a intentarlo.',
	testing_usb_err_mount:
		'Captua no pudo abrir la memoria USB. Sácala, vuelve a conectarla y presiona "Actualizar".',
	testing_usb_err_full:
		'La memoria USB no tiene espacio libre suficiente para estas imágenes. Usa una con más espacio.',
	testing_usb_err_write: 'Captua no pudo escribir en la memoria USB. Revísala e intenta de nuevo.',
	testing_usb_err_name:
		'Uno de los archivos de imagen tiene un nombre que este tipo de memoria no acepta. Avisa al administrador: tiene que revisarlo.',
	testing_usb_err_unmount:
		'Captua copió las imágenes, pero no pudo desmontar la memoria USB. No la saques: avisa al administrador, que tiene que desmontarla.',
	testing_usb_err_volume_empty: 'Este volumen no tiene imágenes para copiar.',
	testing_usb_err_real_volume: 'Captua solo copia a una memoria USB los volúmenes de pruebas.',
	testing_usb_err_volume_busy:
		'Captua está haciendo otra operación con este volumen. Espera un momento e intenta de nuevo.',
	testing_usb_err_read:
		'Captua no pudo leer una de las imágenes guardadas en el equipo. Avisa al administrador: tiene que revisarla.',
	testing_usb_err_exists:
		'La memoria USB ya tiene una carpeta con el nombre que Captua iba a usar. Espera un minuto e intenta de nuevo.',
	testing_usb_skipped: (n: number): string =>
		`${n === 1 ? 'No se pudo copiar 1 imagen' : `No se pudieron copiar ${formatCount(n, 'es')} imágenes`}. Avisa al administrador.`,
	testing_usb_status_unreachable:
		'Captua no puede consultar el avance de la copia en este momento, pero es posible que siga copiando. No saques la memoria USB.',
	testing_usb_err_lost:
		'Captua ya no sabe qué pasó con esta copia. No saques la memoria USB. Avisa al administrador: tiene que desmontarla.',

	// ── Connect to Fisqua: linking the unit to a workspace by a code (NEH-345) ──
	fisqua_link_title: 'Vincular con Fisqua',
	fisqua_link_desc:
		'Vincula este equipo con un espacio de trabajo de Fisqua. Un administrador de ese espacio de trabajo aprueba el código en la página "Escáner" de Fisqua.',
	fisqua_link_restart_warning:
		'Al vincular el equipo, Captua se reinicia, y eso tarda alrededor de un minuto. No lo vincules durante una captura.',
	fisqua_link_name_label: 'Nombre del equipo',
	fisqua_link_name_hint: 'Por ejemplo, el del archivo o el de la sala. Hasta 64 caracteres.',
	fisqua_link_name_invalid: 'Escribe un nombre de 1 a 64 caracteres.',
	fisqua_link_start: 'Obtener un código',
	fisqua_link_requesting: 'Captua le está pidiendo un código a Fisqua…',
	fisqua_link_code_label: 'Código',
	fisqua_link_device_label: 'Identificador del dispositivo',
	fisqua_link_expires: (s: number) => `Vence en ${s} s`,
	fisqua_link_waiting: 'Esperando la aprobación en Fisqua…',
	fisqua_link_lapsed: 'El código venció.',
	fisqua_link_new_code: 'Obtener un código nuevo',
	fisqua_link_applying: 'Código aprobado. Captua está vinculando este equipo…',
	fisqua_link_restarting:
		'Equipo vinculado. Captua se está reiniciando, y eso tarda alrededor de un minuto.',
	fisqua_link_restart_manual: 'Equipo vinculado. Reinicia el equipo para terminar.',
	fisqua_link_restart_btn: 'Reiniciar el equipo',
	fisqua_link_linked: (tenant: string, staging: boolean) =>
		`Equipo vinculado con ${tenant}${staging ? ' (servicio de pruebas de Fisqua)' : ''}.`,
	fisqua_link_current: (tenant: string) => `Este equipo está vinculado con ${tenant}.`,
	fisqua_link_mode_hint:
		'El equipo no está en el modo "Fisqua". Captua solo envía volúmenes a Fisqua en ese modo.',
	fisqua_link_switch_mode: 'Cambiar al modo Fisqua',
	fisqua_link_busy: (s: number) => `Fisqua está ocupado. Captua lo vuelve a intentar en ${s} s.`,
	fisqua_link_retry: (s: number) => `Captua lo vuelve a intentar en ${s} s.`,
	fisqua_link_network: 'Captua no pudo comunicarse con Fisqua. Revisa la conexión del equipo.',
	fisqua_link_cannot_pair:
		'Esta instalación de Fisqua no permite vincular equipos con un código. Pregúntale a quien instaló el equipo.',
	fisqua_link_lost:
		'Fisqua envió los datos de la vinculación, pero no llegaron a este equipo. Obtén un código nuevo y vuelve a aprobarlo.',
	fisqua_link_unknown: 'Fisqua no reconoce este código. Obtén un código nuevo.',
	fisqua_link_wrong_env: 'La respuesta llegó de otro servicio de Fisqua. Captua no cambió nada.',
	fisqua_link_other_workspace: (tenant: string | null) =>
		tenant
			? `Este equipo ya está vinculado con ${tenant} y solo se puede volver a vincular con ese espacio de trabajo. Para pasarlo a otro, pregúntale a quien instaló el equipo.`
			: 'Este equipo ya está vinculado con un espacio de trabajo y solo se puede volver a vincular con ese mismo. Para pasarlo a otro, pregúntale a quien instaló el equipo.',
	fisqua_link_bad_payload:
		'Captua no pudo leer la respuesta de Fisqua y no cambió nada. Obtén un código nuevo.',
	fisqua_link_failed: 'Captua no pudo guardar los datos de la vinculación y no cambió nada.',
	fisqua_link_unverified:
		'Captua guardó los datos de la vinculación, pero no pudo comprobarlos. Reinicia el equipo y vuelve a revisar esta sección.',
	fisqua_link_overridden:
		'Un ajuste del archivo .env del equipo tiene prioridad sobre la vinculación. Pregúntale a quien instaló el equipo.',
	fisqua_link_not_eligible:
		'Se puede vincular un equipo que esté en el modo "Fisqua", o en el modo "Solo en el escáner" si todavía no está vinculado.',
	fisqua_link_held: 'La copia externa está en pausa en este equipo. Vincúlalo cuando se reanude.',
	fisqua_link_rclone_missing:
		'A este equipo le falta el programa que sube los archivos a la copia externa, así que no se puede vincular con un código. Pregúntale a quien instaló el equipo.',
	fisqua_link_busy_capturing: 'Hay una captura en curso. Vincula el equipo cuando termine.',
	fisqua_link_device_id_invalid:
		'El identificador de este dispositivo no es válido. Pregúntale a quien instaló el equipo.',
	fisqua_link_script_too_old:
		'La instalación de este equipo es demasiado antigua para vincularlo con un código. Actualiza Captua o pregúntale a quien instaló el equipo.',
	fisqua_link_script_missing:
		'A este equipo le falta el programa que guarda los datos de la vinculación. Actualiza Captua o pregúntale a quien instaló el equipo.',
	fisqua_link_finishing_uploads:
		'Código aprobado. Antes de vincular el equipo, Captua está terminando una subida. Puede tardar unos minutos.',
	fisqua_link_uploads_still_running:
		'La subida en curso no terminó y Captua no cambió nada. Las subidas quedan en pausa hasta que reinicies el equipo. Después, obtén un código nuevo.',
	fisqua_link_restart_required:
		'Reinicia el equipo antes de obtener un código nuevo. Puede que Captua haya guardado los datos de la vinculación, que solo tienen efecto después de reiniciar el equipo.',
	fisqua_link_last_outcome: (text: string) => `Último intento: ${text}`,
	fisqua_link_offsite_job_running:
		'Captua está liberando espacio en la tarjeta o restaurando archivos en ella. Vincula el equipo cuando termine.',
	fisqua_link_offsite_save_running:
		'Captua está guardando la configuración de la copia externa. Vincula el equipo cuando termine.',
	fisqua_link_finishing_offsite_jobs:
		'Código aprobado. Antes de vincular el equipo, Captua está terminando de liberar espacio en la tarjeta o de restaurar archivos en ella. Puede tardar unos minutos.',
	fisqua_link_offsite_jobs_still_running:
		'Después de diez minutos, Captua todavía estaba liberando espacio en la tarjeta o restaurando archivos en ella, así que no cambió nada. Obtén un código nuevo cuando termine.',
	fisqua_link_prepare_failed:
		'Captua no pudo preparar los datos de la vinculación y no cambió nada. Obtén un código nuevo.',
	fisqua_link_shutting_down:
		'Captua no cambió nada: la aprobación llegó durante el apagado. Obtén un código nuevo cuando Captua vuelva a estar en marcha.',
	fisqua_link_cancel_failed: 'Captua no pudo cancelar el código. Intenta de nuevo.',
	fisqua_link_generic: 'Captua no pudo vincular el equipo por un motivo que no reconoce.',
	fisqua_link_err_read:
		'Captua no pudo comprobar si el equipo está vinculado. Lo vuelve a intentar cada pocos segundos.',
	// ── Settings sections and Network (NEH-253) ─────────────────────────────
	// Provisional Spanish, to be reviewed.
	config_section_network: 'Red',
	config_sections_label: 'Secciones de la configuración',
	config_group_unit: 'Equipo',
	config_subtitle_personal: 'Tu configuración y la red del equipo',
	network_connections_title: 'Conexiones',
	network_wifi_title: 'Wi-Fi',
	network_card_ethernet: 'Ethernet',
	network_card_wifi: 'Wi-Fi',
	network_card_named: (kind: string, device: string) => `${kind} (${device})`,
	network_badge_connected: 'Conectado',
	network_badge_attention: 'Requiere atención',
	network_badge_connecting: 'Conectando',
	network_badge_no_cable: 'Sin cable',
	network_badge_not_connected: 'Sin conexión',
	network_badge_not_available: 'No disponible',
	network_badge_off: 'Desactivado',
	network_badge_sign_in: 'Falta iniciar sesión',
	network_badge_not_installed: 'No instalado',
	network_remote_title: 'Acceso remoto',
	network_remote_desc:
		'Con el acceso remoto, el soporte técnico puede conectarse a este equipo por internet.',
	network_remote_not_connected:
		'El acceso remoto está activado, pero no está conectado. Se vuelve a conectar cuando el equipo tenga conexión a internet.',
	network_remote_off:
		'El acceso remoto está desactivado en este equipo, así que el soporte técnico no puede conectarse.',
	network_remote_needs_login:
		'El acceso remoto está instalado, pero falta iniciar sesión, así que el soporte técnico no puede conectarse. Pregúntale a quien instaló el equipo.',
	network_remote_not_installed: 'El acceso remoto no está instalado en este equipo.',
	network_remote_unavailable:
		'El servicio de acceso remoto no responde. Intenta de nuevo en un momento.',
	network_remote_warnings: (n: number) =>
		n === 1
			? 'El acceso remoto reporta 1 problema.'
			: `El acceso remoto reporta ${formatCount(n, 'es')} problemas.`,
	network_fact_name: 'Nombre',
	network_fact_addresses: 'Direcciones',
	network_eth_empty:
		'Para usar una conexión por cable, conecta un cable de red al equipo. Si hay un cable disponible, es la mejor opción: la conexión por cable es más estable que el Wi-Fi y no necesita contraseña.',
	network_wifi_empty_can: 'Elige una red de la lista de abajo para conectar el equipo.',
	network_wifi_empty_ro: 'El equipo no está conectado a ninguna red Wi-Fi.',
	network_fact_network: 'Red',
	network_fact_wired: 'Por cable',
	network_fact_signal: 'Señal',
	network_fact_ip: 'Dirección IP',
	network_fact_gateway: 'Puerta de enlace',
	network_fact_dns: 'DNS',
	network_fact_mac: 'Dirección MAC',
	network_fact_none: 'No hay',
	network_signal_value: (percent: number, word: string) => `${percent}% (${word})`,
	network_signal_strong: 'fuerte',
	network_signal_good: 'buena',
	network_signal_fair: 'regular',
	network_signal_weak: 'débil',
	network_signal_label: (percent: number) => `Señal ${percent}%`,
	network_warn_try: (text: string) => `Qué puedes hacer: ${text}`,
	network_warn_no_connection_title: 'Sin conexión de red.',
	network_warn_no_connection_body:
		'El equipo no está conectado ni por cable ni por Wi-Fi. Puedes seguir capturando y revisando.',
	network_warn_no_connection_try:
		'Conecta un cable de red o elige una de las redes Wi-Fi de abajo.',
	network_warn_no_address_title: 'Conectado, pero sin dirección IP.',
	network_warn_no_address_body:
		'La red aceptó el equipo, pero no le asignó una dirección. Sin ella, el equipo no se puede comunicar con ningún otro dispositivo, ni ningún dispositivo con él.',
	network_warn_no_address_try: (wifi: boolean): string =>
		wifi
			? 'Olvida la red y vuelve a conectar el equipo a ella. Si eso no funciona, pregúntale a quien administra la red si la red limita qué dispositivos se pueden conectar o exige registrarlos, y dale la dirección MAC que aparece en este recuadro.'
			: 'Desconecta el cable y vuelve a conectarlo. Si eso no funciona, pregúntale a quien administra la red si la red limita qué dispositivos se pueden conectar o exige registrarlos, y dale la dirección MAC que aparece en este recuadro.',
	network_warn_link_local_only_title: 'El equipo solo tiene una dirección local.',
	network_warn_link_local_only_body:
		'Ningún dispositivo de esta red le asignó una dirección, así que el equipo generó una por su cuenta (169.254…). Solo un computador conectado a la misma red local puede comunicarse con el equipo.',
	network_warn_link_local_only_try: (wifi: boolean): string =>
		wifi
			? 'Olvida la red y vuelve a conectar el equipo a ella. Si eso no funciona, pregúntale a quien administra la red.'
			: 'Revisa que el cable esté conectado a un punto de red o a un router encendido. Si es así, pregúntale a quien administra la red.',
	network_warn_no_gateway_title: 'Sin puerta de enlace.',
	network_warn_no_gateway_body:
		'El equipo tiene una dirección, pero no tiene cómo salir de esta red. Desde un dispositivo de la misma red se puede abrir Captua, pero el equipo no tiene acceso a internet.',
	network_warn_no_gateway_try: (wifi: boolean): string =>
		wifi
			? 'Olvida la red y vuelve a conectar el equipo a ella. Si sigue sin puerta de enlace, pregúntale a quien administra la red.'
			: 'Desconecta el cable y vuelve a conectarlo. Si sigue sin puerta de enlace, pregúntale a quien administra la red.',
	network_warn_no_dns_title: 'Sin servidor DNS.',
	network_warn_no_dns_body:
		'El equipo está conectado a la red, pero no puede ubicar sitios por su nombre (por ejemplo, github.com), así que la copia externa y el envío a Fisqua no funcionan.',
	network_warn_no_dns_try: (wifi: boolean): string =>
		wifi
			? 'Olvida la red y vuelve a conectar el equipo a ella. Si eso no funciona, pregúntale a quien administra la red.'
			: 'Desconecta el cable y vuelve a conectarlo. Si eso no funciona, pregúntale a quien administra la red.',
	network_warn_other_title: 'Hay un problema con la conexión.',
	network_readonly:
		'Puedes ver el estado de la red. Los administradores y los operarios pueden conectar el equipo a una red y olvidar redes.',
	network_not_permitted_notice:
		'El sistema de este equipo no le permite a Captua cambiar la red, así que desde aquí no puedes conectar el equipo a una red ni olvidar redes. Para corregirlo, actualiza Captua o pregúntale a quien instaló el equipo.',
	network_not_available:
		'La configuración de red no está disponible en este dispositivo. Solo funciona en un equipo Captua, no en una máquina de desarrollo.',
	network_service_unavailable:
		'El servicio de red del equipo no responde. Intenta de nuevo en un momento.',
	network_err_read: 'Captua no pudo leer el estado de la red.',
	network_err_wifi: 'Captua no pudo leer la lista de redes Wi-Fi.',
	network_no_wifi_device: 'Este equipo no tiene Wi-Fi.',
	network_wifi_list_title: 'Redes Wi-Fi',
	network_wifi_list_desc: 'Redes al alcance del equipo. Elige una para conectarlo.',
	network_wifi_list_desc_ro: 'Redes al alcance del equipo.',
	network_refreshing: 'Actualizando…',
	network_not_rescanned:
		'El sistema de este equipo no le permite a Captua volver a buscar redes, así que la lista muestra las redes que Captua encontró en la última búsqueda.',
	network_wifi_none: 'No hay redes Wi-Fi al alcance.',
	network_kind_open: 'Abierta',
	network_kind_password: 'Con contraseña',
	network_kind_enterprise: 'Con cuenta institucional',
	network_saved_mark: 'Guardada',
	network_connected_mark: '✓ Conectada',
	network_join: 'Conectar',
	network_join_aria: (ssid: string) => `Conectar a ${ssid}`,
	network_saved_title: 'Redes guardadas',
	network_saved_desc: 'El equipo se conecta automáticamente a estas redes cuando están al alcance.',
	network_saved_desc_forget:
		'El equipo se conecta automáticamente a estas redes cuando están al alcance. Al presionar "Olvidar", se borra del equipo la contraseña de esa red.',
	network_saved_none: 'No hay redes guardadas.',
	network_saved_active: 'Conectada ahora',
	network_saved_in_range: 'Al alcance',
	network_saved_out_of_range: 'Fuera de alcance',
	network_saved_meta: (kind: string, where: string) => `${kind} · ${where}`,
	network_forget: 'Olvidar',
	network_forget_aria: (ssid: string) => `Olvidar ${ssid}`,
	network_forgetting: 'Olvidando…',
	network_forget_active_title: (ssid: string) => `¿Olvidar ${ssid}?`,
	network_forget_active_body:
		'El equipo está conectado a esta red en este momento. Si la olvidas, se desconecta de ella y borra la contraseña guardada.',
	network_forget_active_confirm: 'Olvidar y desconectar',
	network_forget_not_permitted: 'El sistema de este equipo no le permitió a Captua olvidar la red.',
	network_forget_gone: 'Esta red ya no estaba guardada.',
	network_forget_failed: 'Captua no pudo olvidar la red. Intenta de nuevo.',
	network_join_title: (ssid: string) => `Conectar a ${ssid}`,
	network_join_open_body: 'Esta red es abierta: no necesita contraseña.',
	network_join_password_body: 'Esta red necesita contraseña.',
	network_join_enterprise_body:
		'Esta red pide iniciar sesión con tu cuenta institucional. Los datos que necesitas están en las instrucciones de tu institución para esta red.',
	network_password_placeholder: 'Contraseña de la red',
	network_enterprise_password_placeholder: 'Tu contraseña institucional',
	network_password_note:
		'La contraseña queda guardada en este equipo. Cualquier persona con acceso de administrador al equipo puede leerla.',
	network_username_hint: 'Por lo general, tu correo institucional completo.',
	network_server_label: 'Nombre del servidor de autenticación',
	network_server_hint:
		'Antes de enviar tu contraseña, el equipo verifica que el servidor con el que se comunica tenga este nombre.',
	network_more_options: 'Más opciones',
	network_outer_identity: 'Identidad anónima',
	network_outer_identity_hint: 'Déjala en blanco, a menos que tu institución te pida una.',
	network_method: 'Método',
	network_method_peap: 'PEAP con MSCHAPv2 (el más común)',
	network_method_ttls_pap: 'TTLS con PAP',
	network_method_ttls_mschapv2: 'TTLS con MSCHAPv2',
	network_joining_title: (ssid: string) => `Conectando a ${ssid}`,
	network_joining_body:
		'El equipo se está conectando y le pide una dirección a la red. Puede tardar unos minutos.',
	network_joining_no_answer: 'El equipo todavía no responde. Puede estar cambiando de red.',
	network_joined_title: (ssid: string) => `Conectado a ${ssid}`,
	network_joined_body: 'El equipo está conectado.',
	network_joined_address: (address: string) =>
		`El equipo está conectado y tiene la dirección ${address}.`,
	network_joined_saved:
		'La red quedó guardada: el equipo se conectará automáticamente a ella cuando esté al alcance.',
	network_failed_title: (ssid: string) => `No se pudo conectar a ${ssid}`,
	network_fail_wrong_password:
		'La red no aceptó la contraseña. Revísala (fíjate en las mayúsculas y minúsculas) y vuelve a intentarlo.',
	network_fail_wrong_credentials:
		'La red no aceptó el usuario o la contraseña. Revisa los dos; muchas instituciones piden el correo completo, como nombre@ejemplo.edu.',
	network_fail_server_name_mismatch:
		'El servidor de autenticación de esta red tiene un nombre distinto del que escribiste. Revisa el nombre del servidor en las instrucciones de tu institución para esta red.',
	network_fail_server_names: (names: string) =>
		`El servidor se identificó con estos nombres: ${names}.`,
	network_fail_server_not_trusted:
		'Este equipo no confía en el certificado del servidor de autenticación. Revisa el nombre del servidor; si es correcto, pregúntale al área de sistemas de tu institución qué certificado usa la red.',
	network_fail_timeout:
		'La red no respondió a tiempo. Acerca el equipo al punto de acceso o vuelve a intentarlo en un minuto.',
	network_fail_not_permitted:
		'El sistema del equipo no permitió el cambio. Reinicia el equipo y vuelve a intentarlo; si pasa otra vez, presiona "Reportar un problema". Para enviar el reporte se necesita conexión a internet.',
	network_fail_failed:
		'El equipo no pudo conectarse a la red. Vuelve a intentarlo; si pasa otra vez, presiona "Reportar un problema". Para enviar el reporte se necesita conexión a internet.',
	network_restored_true: 'El equipo volvió a conectarse a la red Wi-Fi que tenía antes.',
	network_restored_false: 'El equipo no pudo volver a conectarse a la red Wi-Fi que tenía antes.',
	network_lost_title: 'Captua no puede comunicarse con el equipo',
	network_lost_body:
		'El equipo dejó de responder. Puede que ahora esté en otra red. Para ver a qué red está conectado, ve a Configuración › Red en la pantalla del propio equipo.',
	network_refusal_ssid_invalid:
		'No se puede usar el nombre de esta red: debe tener entre 1 y 32 caracteres, sin saltos de línea.',
	network_refusal_password_required: 'Escribe la contraseña.',
	network_refusal_password_invalid: 'La contraseña no puede tener saltos de línea.',
	network_refusal_password_length: 'Una contraseña de Wi-Fi tiene entre 8 y 63 caracteres.',
	network_refusal_identity_required: 'Escribe tu usuario.',
	network_refusal_identity_invalid: 'El usuario no puede tener saltos de línea.',
	network_refusal_anonymous_identity_invalid:
		'La identidad anónima no puede tener saltos de línea.',
	network_refusal_method_required: 'Elige un método.',
	network_refusal_server_name_required: 'Escribe el nombre del servidor de autenticación.',
	network_refusal_server_name_invalid:
		'Escribe un nombre de servidor como radius.ejemplo.edu, no una dirección IP.',
	network_refusal_inner_method_invalid: 'PEAP solo funciona con MSCHAPv2. Elige otro método.',
	network_refusal_not_permitted: 'El sistema de este equipo no le permite a Captua cambiar la red.',
	network_refusal_join_in_progress:
		'El equipo ya se está conectando a una red. Espera a que termine y vuelve a intentarlo.',
	network_refusal_other:
		'El equipo no aceptó la solicitud. Revisa los campos y vuelve a intentarlo.',
	network_err_request:
		'Captua no pudo comunicarse con el equipo. Revisa la conexión y vuelve a intentarlo.',
	network_ind_connected: 'Conectado',
	network_ind_problem: 'Problema de red',
	network_ind_offline: 'Sin conexión de red',
	network_ind_label: (state: string, name: string | null, signal: number | null) =>
		name === null
			? state
			: signal === null
				? `${state} · ${name}`
				: `${state} · ${name} · señal ${signal}%`,
	network_ind_unknown: 'Estado de la red desconocido',
	network_ind_connecting: 'Conectando',
	network_stale: (time: string) =>
		`No se pudo actualizar el estado de la red. Lo que ves es de la última actualización: ${time}.`,
	network_unknown_title: 'Captua no pudo saber si el equipo se conectó',
	network_unknown_body:
		'Revisa el estado de la red en esta página para ver a qué red está conectado el equipo.',
	network_not_received_title: 'El equipo no recibió la solicitud',
	network_not_received_body: 'Presiona "Reintentar" para enviarla de nuevo.',

	// ── Colour card shots (NEH-340) ──────────────────────────────────────────
	cc_title: 'Tarjeta de color',
	cc_heading: 'Toma las fotos de la tarjeta de color',
	cc_reason_start:
		'Este volumen todavía no tiene páginas. Antes de capturar la primera, toma una foto de la tarjeta de color con cada cámara.',
	cc_reason_begun_without:
		'Este volumen ya tiene páginas, pero no tiene fotos de la tarjeta de color. Tómalas ahora con cada cámara.',
	cc_reason_settings_changed:
		'Después de las últimas fotos de la tarjeta de color se cambió la configuración de las cámaras. Tómalas de nuevo con cada cámara.',
	cc_how:
		'Pon la tarjeta de color bajo cada cámara, con la misma luz que usas para las páginas, y tómale una foto.',
	cc_take: 'Tomar foto',
	cc_take_again: 'Tomar de nuevo',
	cc_taking: 'Tomando la foto…',
	cc_no_shot: 'Todavía no hay foto',
	cc_shot_raw: 'La foto quedó guardada. Es un archivo RAW y no se puede mostrar aquí.',
	cc_shot_unshown: 'La foto quedó guardada, pero Captua no pudo mostrarla aquí.',
	cc_shot_alt: (camera: string) => `Foto de la tarjeta de color tomada con ${camera}`,
	cc_continue: 'Continuar',
	cc_skip: 'Omitir',
	cc_skip_title: '¿Omitir las fotos de la tarjeta de color?',
	cc_skip_body:
		'Captua le pondrá a este volumen una marca que indica que no tiene fotos de la tarjeta de color.',
	cc_skip_confirm: 'Omitir las fotos',
	cc_opening: 'Captua está preparando las fotos de la tarjeta de color…',
	cc_needed: 'Toma u omite las fotos de la tarjeta de color antes de capturar.',
	cc_err_camera_busy:
		'Esta cámara está tomando otra foto. Espera un momento y vuelve a intentarlo.',
	cc_err_not_connected: (camera: string) =>
		`Captua no puede comunicarse con ${camera}. Revisa el cable de la cámara y vuelve a intentarlo.`,
	cc_err_capture_failed: (camera: string) =>
		`No se tomó ninguna foto con ${camera}. Vuelve a intentarlo con esa cámara.`,
	cc_err_set_gone:
		'En otra pantalla ya se tomaron u omitieron estas fotos de la tarjeta de color. Esta pantalla muestra ahora lo que hay en el equipo.',
	cc_err_shots_missing: 'Antes de continuar, toma una foto con cada cámara.',
	cc_err_volume_gone: 'Este volumen ya no está en el equipo.',
	cc_err_timeout:
		'Captua no recibió a tiempo el resultado de la foto. Esta pantalla muestra ahora lo que hay en el equipo.',
	cc_err_unread: 'Captua no pudo leer las fotos de la tarjeta de color de este volumen.',
	cc_err_failed: 'La solicitud no se completó. Vuelve a intentarlo.',
	cc_err_busy: 'Espera a que termine la captura en curso y vuelve a intentarlo.',
	cc_flag_none: 'Sin fotos de la tarjeta de color',
	cc_flag_skipped: 'Fotos de la tarjeta de color omitidas',
	cc_flag_title:
		'Captua envía este volumen a Fisqua con una marca que indica que no tiene fotos de la tarjeta de color.',
	cc_sets_open: 'Fotos de la tarjeta de color',
	cc_sets_title: 'Fotos de la tarjeta de color',
	cc_sets_empty: 'Este volumen no tiene fotos de la tarjeta de color.',
	cc_set_heading: (n: number, date: string) => `Grupo ${n} · ${date}`,
	cc_set_by: (name: string) => `Por ${name}`,
	cc_outcome_taken: 'Tomadas',
	cc_outcome_skipped: 'Omitidas',
	cc_outcome_open: 'Sin terminar',
	cc_shot_camera: (n: number) => `Cámara ${n}`,
	cc_delivery_sent: 'Enviadas a la copia externa',
	cc_delivery_waiting: 'Pendientes de envío a la copia externa',
	cc_delivery_waiting_because: (reason: string) =>
		`Pendientes de envío a la copia externa: ${reason}`,
	cc_delivery_undeliverable: (reason: string) =>
		`No se pueden enviar a la copia externa: ${reason}`,
	cc_reason_staging_failed: 'Captua no pudo preparar un archivo para el envío',
	cc_reason_file_unstable: 'un archivo todavía se estaba escribiendo',
	cc_reason_listed_without_sha1:
		'un archivo aparece en la copia externa sin checksum para compararlo',
	cc_reason_unverified: 'todavía no se pudo verificar la copia de un archivo',
	cc_reason_file_missing: 'falta en el equipo un archivo de las fotos',
	cc_reason_upload_refused: 'la copia externa rechazó una de las fotos',
	cc_setting_label: 'Pedir fotos de la tarjeta de color',
	cc_setting_desc:
		'Con esta opción activada, la pantalla de captura pide una foto de la tarjeta de color con cada cámara al empezar cada volumen y cada vez que se cambia la configuración de las cámaras. Captua envía a Fisqua los volúmenes que se capturen con la opción desactivada, con una marca que indica que no tienen fotos de la tarjeta de color.',
	cc_setting_error: 'Captua no pudo guardar el cambio. Vuelve a intentarlo.',

	// ── Moving a hand-made volume's captures into a volume from Fisqua (NEH-419),
	// and a move the unit could not settle (NEH-420) ─────────────────────────
	adopt_action: 'Mover las capturas a un volumen de Fisqua',
	adopt_action_desc:
		'Usa esta opción si las capturas se tomaron en este volumen, creado a mano, y después Fisqua asignó el volumen al que pertenecen. Captua las mueve a ese volumen y les pone los nombres de archivo que le corresponden.',
	adopt_target_heading: 'Elige el volumen de Fisqua',
	adopt_target_desc:
		'Captua muestra los volúmenes vacíos que asignó Fisqua, excepto los que guarda solo en este equipo.',
	adopt_target_empty:
		'No hay ningún volumen de Fisqua vacío al que se puedan mover estas capturas.',
	adopt_plan_heading: 'Lo que Captua va a hacer',
	adopt_plan_summary: (
		records: number,
		images: number,
		sets: number,
		source: string,
		target: string
	): string =>
		`Captua moverá ${adoptRecordsEs(records)}, con ${adoptImagesEs(images)} y ${adoptGroupsEs(sets)} de fotos de la tarjeta de color, de ${source} a ${target}.`,
	adopt_plan_summary_no_sets: (
		records: number,
		images: number,
		source: string,
		target: string
	): string =>
		`Captua moverá ${adoptRecordsEs(records)}, con ${adoptImagesEs(images)}, de ${source} a ${target}.`,
	adopt_plan_new_names: 'Nombres de archivo nuevos',
	adopt_plan_next:
		'Captua les cambiará el nombre a los archivos en este equipo y los volverá a subir a la copia externa con los nombres nuevos.',
	adopt_plan_old_copies:
		'Los archivos que ya están en la copia externa con los nombres anteriores seguirán allí hasta que alguien los elimine a mano.',
	adopt_plan_confirm: 'Mover las capturas',
	adopt_refused_title: 'Captua no puede mover estas capturas',
	adopt_refused_unchanged: 'Captua no cambió nada.',
	adopt_err_unfinished:
		'En este equipo hay capturas que quedaron a medio mover: Captua se detuvo antes de terminar y no pudo devolverlas a donde estaban. Mientras eso no se repare, Captua no mueve más capturas.',
	adopt_err_unfinished_do: 'En Resumen aparece lo que hay que hacer.',
	adopt_err_volume_gone: (name: string): string => `${name} ya no está en este equipo.`,
	adopt_err_same_volume: 'El volumen que elegiste es este mismo.',
	adopt_err_same_volume_do: 'Elige otro volumen.',
	adopt_err_testing: (name: string): string =>
		`${name} es un volumen de prueba, y Captua no mueve capturas entre volúmenes de prueba y volúmenes reales.`,
	adopt_err_source_no_stem: (source: string): string => `${source} no tiene raíz.`,
	adopt_err_target_no_stem: (target: string): string =>
		`${target} no tiene raíz, así que Captua no puede ponerles a las capturas sus nombres nuevos.`,
	adopt_err_target_no_stem_do: 'Asígnale como raíz su código de referencia en Fisqua.',
	adopt_err_target_not_assigned: (target: string): string =>
		`${target} no tiene código de referencia en Fisqua, así que no lo asignó Fisqua.`,
	adopt_err_target_not_assigned_do: 'Elige un volumen de la cola de Fisqua.',
	adopt_err_target_withdrawn: (target: string): string => `Fisqua retiró ${target} de la cola.`,
	adopt_err_sent: (name: string): string =>
		`Captua ya envió ${name} a Fisqua o lo tiene pendiente de envío.`,
	adopt_err_kept: (name: string): string =>
		`Captua guarda ${name} solo en este equipo, así que nunca sube sus archivos a la copia externa.`,
	adopt_err_kept_do: 'Inclúyelo primero en el modo actual.',
	adopt_err_sub_volumes: (source: string): string => `${source} contiene otros volúmenes.`,
	adopt_err_no_images: (source: string): string => `${source} no tiene imágenes para mover.`,
	adopt_err_open_set: (source: string): string =>
		`En ${source} hay un grupo de fotos de la tarjeta de color sin terminar.`,
	adopt_err_open_set_do: (source: string): string =>
		`Primero toma u omite las fotos de la tarjeta de color de ${source}.`,
	adopt_err_target_not_empty: (target: string): string =>
		`${target} no está vacío: tiene registros, imágenes o grupos de fotos de la tarjeta de color, tomados u omitidos, o ya se capturó en él.`,
	adopt_err_target_not_empty_do: 'Elige un volumen vacío.',
	adopt_err_target_names_held: (target: string): string =>
		`En la copia externa ya hay archivos con los nombres de archivo de ${target}, así que Captua no puede subir las capturas con esos nombres.`,
	adopt_err_offsite_config:
		'La copia externa de los archivos de imagen no está bien configurada en este equipo.',
	adopt_err_offsite_config_do: 'Pregúntale a quien instaló el equipo.',
	adopt_err_storage:
		'Captua no puede escribir en el almacenamiento donde guarda las imágenes, así que no puede cambiarles el nombre a los archivos.',
	adopt_err_outside_storage: (name: string): string =>
		`Algunos archivos de ${name} tienen una ruta fuera del almacenamiento del equipo, así que Captua no puede moverlos.`,
	adopt_err_handed_over: (source: string): string =>
		`Algunos registros de ${source} ya no están en estado Capturado: se enviaron a revisión o ya se revisaron.`,
	adopt_err_handed_over_do:
		'Si están en revisión, primero retira el volumen con "Retirar de revisión".',
	adopt_err_freed: (source: string): string =>
		`Algunos archivos de ${source} están guardados en la copia externa y ya no están en la tarjeta.`,
	adopt_err_freed_do: 'Primero restaura el volumen desde "Espacio en la tarjeta".',
	adopt_err_outside_own_folder: (source: string): string =>
		`Algunos archivos de ${source} no están en la carpeta propia del volumen.`,
	adopt_err_file_missing: (source: string): string =>
		`Faltan en este equipo algunos archivos de las imágenes o de las fotos de la tarjeta de color de ${source}.`,
	adopt_err_not_verified: (source: string): string =>
		`Todavía hay archivos de ${source} sin verificar en la copia externa.`,
	adopt_err_not_verified_do: 'Espera a que Captua termine de copiarlos y vuelve a intentarlo.',
	adopt_err_capture_list: (source: string, target: string): string =>
		`La lista que Captua tiene de las capturas de ${source} no coincide con los archivos del volumen, así que Captua no puede pasarla a ${target}.`,
	adopt_err_names: (source: string): string =>
		`Algunos archivos de ${source} tienen nombres que no corresponden a los nombres de archivo del volumen, así que Captua no puede ponerles nombres nuevos.`,
	adopt_err_thumbnail_shared: (source: string): string =>
		`Dos imágenes de ${source} comparten una miniatura, así que Captua no puede mover esa miniatura con las dos imágenes.`,
	adopt_err_unowned_files: (source: string): string =>
		`En las carpetas de ${source} hay archivos que no son de ninguna de sus imágenes ni de sus fotos de la tarjeta de color.`,
	adopt_err_name_taken:
		'Algunos de los nombres de archivo nuevos ya están en uso en este equipo o en la copia externa.',
	adopt_err_volume_held:
		'Captua está exportando uno de estos volúmenes, copiándolo a una memoria USB o preparando sus archivos para la copia externa.',
	adopt_err_volume_held_do: 'Espera a que termine y vuelve a intentarlo.',
	adopt_done_heading: 'Captua movió las capturas',
	adopt_done_summary: (
		records: number,
		images: number,
		sets: number,
		source: string,
		target: string
	): string =>
		`Captua movió ${adoptRecordsEs(records)}, con ${adoptImagesEs(images)} y ${adoptGroupsEs(sets)} de fotos de la tarjeta de color, de ${source} a ${target}.`,
	adopt_done_summary_no_sets: (
		records: number,
		images: number,
		source: string,
		target: string
	): string =>
		`Captua movió ${adoptRecordsEs(records)}, con ${adoptImagesEs(images)}, de ${source} a ${target}.`,
	adopt_done_uploading:
		'Captua está volviendo a subir los archivos a la copia externa con sus nombres nuevos.',
	adopt_done_delete: (source: string): string => `Eliminar ${source}`,
	adopt_done_delete_desc: (source: string, target: string): string =>
		`${source} quedó vacío. Si lo eliminas, no se pierde nada: las capturas están en ${target}.`,
	adopt_closed_line: (target: string): string =>
		`Captua movió las capturas de este volumen a ${target}. En este volumen ya no se pueden tomar capturas nuevas. Se puede eliminar.`,
	adopt_closed_refusal:
		'Captua movió las capturas de este volumen a otro volumen, así que en este ya no se puede capturar nada más.',
	unsettled_heading: 'Captua no terminó de mover unas capturas',
	unsettled_what: (source: string, target: string): string =>
		`Captua se detuvo mientras movía las capturas de ${source} a ${target} y no pudo terminar de moverlas ni devolverlas a ${source}.`,
	unsettled_missing: (name: string): string => `Falta este archivo en el equipo: ${name}`,
	unsettled_blocked: (source: string, target: string): string =>
		`Hasta que esto se repare, nadie puede capturar ni hacer cambios en ${source} ni en ${target}. Esto no afecta a los demás volúmenes.`,
	unsettled_repair: 'Reparar',
	unsettled_repair_desc:
		'Captua trae el archivo de la copia externa, lo comprueba y después termina de mover las capturas o las devuelve a donde estaban.',
	unsettled_repairing: 'Captua está reparando las capturas que quedaron a medio mover…',
	unsettled_done_finished: (target: string): string =>
		`Captua reparó el problema y terminó de mover las capturas: ya están en ${target}.`,
	unsettled_done_undone: (source: string): string =>
		`Captua reparó el problema y devolvió las capturas a ${source}.`,
	unsettled_err_mismatch: (name: string): string =>
		`Captua no pudo reparar el problema: el archivo ${name} de la copia externa no coincide con su checksum.`,
	unsettled_err_absent: (name: string): string =>
		`Captua no pudo reparar el problema: ${name} no está en la copia externa.`,
	unsettled_err_never_copied: (name: string): string =>
		`Captua no pudo reparar el problema: nunca subió ${name} a la copia externa.`,
	unsettled_no_repair:
		'Captua no puede reparar el problema desde aquí. Pregúntale a quien instaló el equipo.',
	unsettled_operator:
		'Por ahora no se puede trabajar en este volumen. Captua ya les indicó a los administradores qué hacer.',
	adopt_err_in_progress: 'Captua ya está moviendo las capturas de otro volumen en este equipo.',
	adopt_err_in_progress_do: 'Espera a que termine y vuelve a intentarlo.',
	adopt_err_listing:
		'Captua no pudo consultar la copia externa, así que no puede saber si los nombres de archivo nuevos ya están en uso allí.',
	adopt_err_listing_do: 'Revisa la conexión a internet del equipo y vuelve a intentarlo.',
	adopt_err_records_changed: (source: string): string =>
		`Mientras Captua se preparaba para mover las capturas de ${source}, se agregaron registros a ese volumen.`,
	adopt_err_records_changed_do: (source: string): string =>
		`Vuelve a intentarlo cuando nadie esté capturando en ${source}.`,
	adopt_failed_restored: 'Captua no pudo mover las capturas y dejó todo como estaba.',
	adopt_failed_restored_do:
		'Vuelve a intentarlo. Si pasa otra vez, pregúntale a quien instaló el equipo.',
	adopt_failed_pending:
		'Captua se detuvo mientras movía las capturas, y quedaron a medio mover. Al arrancar de nuevo el equipo, Captua terminará de moverlas o las devolverá a donde estaban.',
	adopt_failed_pending_do: 'Reinicia el equipo.',
	adopt_done_pending:
		'Captua movió las capturas. Le falta un último paso, que hará al arrancar de nuevo el equipo.',
	adopt_plan_project: (source: string, target: string): string =>
		`${source} y ${target} están en proyectos distintos. Los registros pasarán al proyecto de ${target}.`,
	adopt_err_ask_installer: 'Pregúntale a quien instaló el equipo.',

	// ── Offsite settings (Settings → Offsite copy, NEH-341) ──────────────────
	offsite_set_title: 'Configuración de la copia externa',
	offsite_set_desc:
		'El bucket y las claves que este equipo usa para la copia externa. Tráelos en una memoria USB o escríbelos aquí.',
	offsite_set_none: 'Este equipo no tiene guardada la configuración de la copia externa.',
	offsite_set_bucket: 'Bucket',
	offsite_set_tenant: 'Carpeta de la institución (TENANT)',
	offsite_set_key_id: 'ID de la clave',
	offsite_set_app_key: 'Clave de aplicación',
	offsite_set_public_key: 'Clave pública del catálogo',
	offsite_set_key_note:
		'Las claves quedan guardadas en este equipo. Cualquier persona con acceso de administrador al equipo puede leerlas.',
	offsite_set_import: 'Importar desde una memoria USB',
	offsite_set_import_desc:
		'Llena la plantilla en tu computador y guárdala con el nombre captua-offsite.txt directamente en una memoria USB, fuera de cualquier carpeta. Conecta la memoria al equipo y móntala en la sección Almacenamiento. Luego elígela aquí.',
	offsite_set_choose_drive: 'Memoria USB',
	offsite_set_no_drive:
		'No hay ninguna memoria USB montada. Primero monta la memoria en la sección Almacenamiento.',
	offsite_set_enter: 'Escribir a mano',
	offsite_set_template: 'Descargar la plantilla',
	offsite_set_save: 'Comprobar y guardar',
	offsite_set_saving: 'Comprobando el bucket…',
	offsite_set_replace: 'Reemplazar la clave guardada',
	offsite_set_replace_desc:
		'Este equipo ya tiene otra clave. Al guardar, Captua la reemplaza por la nueva.',
	offsite_set_saved_restarting:
		'Configuración guardada. Captua se está reiniciando para empezar a usarla.',
	offsite_set_saved_restart_needed:
		'Configuración guardada. Reinicia el equipo para que Captua empiece a usarla.',
	offsite_set_unchanged: 'El equipo ya tiene esta configuración. Captua no cambió nada.',
	offsite_set_stick_deleted: 'Captua borró el archivo de la memoria.',
	offsite_set_stick_not_deleted:
		'Captua no pudo borrar el archivo de la memoria. Bórralo tú antes de sacar la memoria del equipo.',
	offsite_set_stick_kept: 'El archivo sigue en la memoria.',
	offsite_set_switch_mode: 'Elige el modo "Solo copia externa" en Configuración › Este equipo',
	offsite_err_busy:
		'Hay una captura o un envío de archivos en curso. Intenta de nuevo en unos minutos.',
	offsite_err_pairing:
		'Captua está vinculando este equipo con Fisqua. Intenta de nuevo cuando termine.',
	offsite_err_restart_first:
		'Para cambiar la configuración de la copia externa, primero hay que reiniciar el equipo. Reinícialo desde la sección Energía y vuelve a intentarlo.',
	offsite_err_unverified:
		'Es posible que Captua haya guardado la configuración, pero no pudo comprobarla. Reinicia el equipo y vuelve a revisar esta sección.',
	offsite_err_overridden:
		'Captua guardó la configuración, pero otro ajuste del equipo tiene prioridad sobre ella. Pregúntale a quien instaló el equipo.',
	offsite_err_fisqua:
		'Este equipo está vinculado con Fisqua, que le da la configuración de la copia externa.',
	offsite_err_unit_not_ready:
		'Este equipo no puede guardar la configuración de la copia externa hasta que se actualice. Pregúntale a quien instaló el equipo.',
	offsite_err_held:
		'La copia externa está en pausa en este equipo. Guarda la configuración cuando se reanude.',
	offsite_err_other_tenant:
		'Este equipo ya guarda la copia externa en otra carpeta de institución, y eso no se puede cambiar desde aquí. Pregúntale a quien instaló el equipo.',
	offsite_err_replace:
		'Este equipo ya tiene otra clave. Marca "Reemplazar la clave guardada" para guardar la nueva.',
	offsite_set_err_listing:
		'Captua no pudo abrir el bucket con esta configuración. Revisa el bucket, el ID de la clave, la clave de aplicación y la carpeta de la institución, y comprueba que el equipo esté conectado a internet.',
	offsite_err_saved_key_unusable:
		'Captua guardó la configuración, pero con la clave que ya estaba guardada en el equipo no puede abrir el bucket. Si este ID de la clave tiene una clave de aplicación nueva, marca "Reemplazar la clave guardada" y guarda de nuevo.',
	offsite_err_not_saved: 'Captua no guardó la configuración y no cambió nada en el equipo.',
	offsite_err_not_a_drive: 'Elige una memoria USB montada en la sección Almacenamiento.',
	offsite_err_file_missing:
		'Captua no encontró captua-offsite.txt directamente en la memoria, fuera de cualquier carpeta.',
	offsite_err_file_not_settings:
		'El captua-offsite.txt de la memoria no es un archivo de configuración hecho con la plantilla.',
	offsite_err_file_unreadable: 'Captua no puede leer el captua-offsite.txt de la memoria.',
	offsite_err_file_not_deletable:
		'Captua no importó captua-offsite.txt porque después no podría borrarlo de la memoria. Usa una memoria USB con formato FAT32 o exFAT.',
	offsite_err_bad_line: (line: number): string =>
		`La línea ${line} de captua-offsite.txt no es ni un comentario ni un ajuste.`,
	offsite_err_unknown_key: (line: number): string =>
		`La línea ${line} de captua-offsite.txt tiene un ajuste que no está en la plantilla.`,
	offsite_err_duplicate: (field: string): string => `"${field}" aparece más de una vez.`,
	offsite_err_missing: (field: string): string => `Falta "${field}".`,
	offsite_err_empty: (field: string): string => `"${field}" no tiene valor.`,
	offsite_err_bad_value: (field: string): string => `El valor de "${field}" no es válido.`,
	offsite_err_other: 'Captua no pudo guardar la configuración de la copia externa.',

	// ── API client messages ──────────────────────────────────────────────────
	api_power_ack: 'Orden recibida. El equipo la ejecutará en unos segundos.',
	api_request_failed: 'Error en la solicitud'
};
