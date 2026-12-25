# andrho_odoo

La imagen Docker del ERP de AndRho: Odoo 19 Community con el módulo
`andrho_core`. Cada cliente que se registra en AndRho recibe un contenedor con
esta imagen (`VPS/odoo/provision-client.sh`), su propia base de datos con
Inventario (`stock`) y los módulos que la API decidió en el registro.

```sh
docker build -t andrho-odoo:19.0 .
```

## Actualizar los ERPs de los clientes

Una imagen nueva **no llega sola** a los clientes que ya existen: cada
contenedor sigue con la imagen con la que se creó, y su base de datos debe
actualizarse (`-u`) antes de arrancar con el código nuevo. Todo cambio a
`addons/` sigue estos pasos (los scripts están en `deploy/`):

1. **Sube la versión** del módulo en su `__manifest__.py` (`19.0.1.3.0` →
   `19.0.1.4.0`). Sin eso las migraciones no corren.
2. **Lo que hace la instalación, hazlo también en una migración.** Un
   `post_init_hook` solo corre en bases nuevas; para las que ya existen va
   en `migrations/<versión>/post-migrate.py` (así se hizo el español:
   `hooks.set_spanish` lo llaman el hook y la migración 19.0.1.3.0).
3. **Prueba la actualización en tu máquina** desde la versión que tienen los
   clientes:
   ```sh
   ssh root@vps.andrho.com 'docker inspect -f "{{index .Config.Labels \"andrho.release\"}}" odoo-andrho'
   bash deploy/test-upgrade.sh <esa versión>     # KEEP=1 para verla en :18069
   ```
4. **Merge a `main`.**
5. **En el VPS, un solo comando:**
   ```sh
   bash /root/andrho_odoo/deploy/release.sh                 # DRY_RUN=1 para ver el plan
   CANARY_ONLY=1 bash /root/andrho_odoo/deploy/release.sh   # solo el ERP de AndRho primero
   ```
   Construye `andrho-odoo:<commit>`, guarda la imagen anterior como
   `andrho-odoo:19.0-prev`, instala estos scripts en `/opt/andrho/VPS/odoo/`,
   actualiza primero el ERP de AndRho (`odoo-andrho`) y, si sale bien, a
   todos los demás. Antes de tocar a cada cliente respalda su base y sus
   archivos en `/opt/andrho/backups/<cliente>/` (guarda los últimos 5). Cada
   contenedor queda con la etiqueta `andrho.release=<commit>` y cada paso en
   `/opt/andrho/releases.log`. Cada ERP se detiene cerca de un minuto.
6. **Si algo se rompe:** `bash /opt/andrho/VPS/odoo/rollback-client.sh <cliente>`
   devuelve su base y sus archivos al último respaldo y su contenedor a la
   imagen anterior (se pierde lo que el cliente hizo después del respaldo).

Los módulos nuevos de `addons/` entran solos a la lista que se actualiza.
**Nunca** se vuelve a correr `provision-client.sh` para un cliente que ya
existe.

La primera vez, el VPS todavía no tiene `deploy/`:
`git -C /root/andrho_odoo fetch && git -C /root/andrho_odoo checkout --detach origin/main`
y luego el paso 5.

### Qué hace `andrho_core` (`addons/andrho_core`)

| Pieza | Archivo |
|---|---|
| **Entrada sin login** desde el botón ERP del panel: `/andrho/sso?t=<token>` valida un token firmado por andrho-api (HMAC-SHA256 con `andrho.sso_secret`, 60 s, un solo uso), crea al usuario de AndRho si es su primera vez (dueño y admins con los permisos del administrador; el resto, usuario de inventario) y abre la sesión. | `models/sso.py`, `models/res_users.py`, `controllers/main.py` |
| `/web/login` y el cierre de sesión llevan de vuelta al panel de AndRho (`andrho.dashboard_url`). `?local=1` deja el formulario de Odoo para soporte. | `controllers/main.py` |
| **Español de Guatemala por defecto** (19.0.1.3.0): al instalar (y en la migración para los ERPs que ya existen) activa `es_GT` con sus traducciones (Odoo carga es → es_419 → es_GT), lo pone a todos los usuarios, a la empresa y como idioma de los contactos nuevos, y la zona horaria America/Guatemala donde no había. Los usuarios que crea la entrada desde el panel nacen en `es_GT`. Los módulos que se instalan después llegan traducidos. Para los clientes que ya existen: ver «Actualizar los ERPs de los clientes». | `hooks.py` (`set_spanish`), `models/res_users.py`, `migrations/19.0.1.3.0` |
| **Inicio con tus módulos** (19.0.1.2.0): todos entran a `/odoo/inicio`, una tarjeta por módulo instalado y visible para el usuario (ícono, nombre en español y para qué sirve), Ajustes al final; Apps, Discuss, Link Tracker y Tests no salen. Es también la acción de inicio de cada usuario y el primer elemento del menú de apps. La migración mueve a quienes seguían en Inventario. Para los clientes que ya existen: ver «Actualizar los ERPs de los clientes». | `data/home.xml`, `static/src/home/*`, `migrations/19.0.1.2.0` |
| **Marca AndRho**: barra tinta con la línea menta, acciones en teal, Inter y Space Grotesk, el logo de AndRho en el menú de apps, título "AndRho ERP", sin "Powered by Odoo" ni enlaces a odoo.com, y "Volver a AndRho" en el menú del usuario. | `static/src/scss/*`, `static/src/js/webclient_cleanup.js`, `views/webclient_templates.xml` |
| **Cómo contactar a cada contacto**: en `res.partner`, medio preferido (Messenger o WhatsApp), WhatsApp (solo si la persona escribió), fecha y canal del aviso de datos (`andrho_set_reach`), y las etiquetas "Cliente" y "Prospecto". | `models/res_partner.py`, `data/partner_tags.xml` |
| **`mail` neutralizado** (sección 3): ningún correo sale (`ir.mail_server.send_email`), crons de correo, *publisher warranty* y digest apagados, Discuss oculto, chatter y actividades ocultos. El tracking se conserva. | `hooks.py`, `models/ir_mail_server.py` |

### `andrho_live_sale` (`addons/andrho_live_sale`): venta en vivo

Lives de Facebook e Instagram (founder/live-sale-spec.md). andrho-api habla
con Meta y llama a los métodos `andrho_*` por JSON-RPC; aquí vive lo
operativo:

| Modelo | Qué es |
|---|---|
| `andrho.live.sale` | Un live: estado (Preparando → Organizado → En vivo → Terminado), enlace, números. Su lista es el **historial de lives**. |
| `andrho.live.sale.line` | Un artículo del live con su nombre corto ("blusa roja 2"), precio y estado (disponible, apartado, confirmado, sin vender, publicado). |
| `andrho.live.card` | La tarjeta de envío de un comprador: sus artículos, teléfono, dirección, descuento y la **reserva en inventario** (transferencia de salida reservada). Reporte PDF: 4 tarjetas de 10 × 10 cm por hoja carta. |
| `andrho.live.buyer` | Cliente o prospecto del live (`kind`). Guarda por separado el id de sus comentarios (`commenter_id`) y su id de Messenger (`psid`), sus lives, cómo llegó y cuándo pasó a cliente; compras, total y cliente frecuente (lealtad, `andrho.live.loyalty_*`). |

**CRM desde los lives (19.0.1.1.0):** un comentario que coincide con un
artículo crea o actualiza el contacto con la etiqueta **Cliente**, ligado a
la línea (`partner_id`) y al live (`andrho_reserve` → `andrho_find_or_create`).
Quien comenta sin coincidir, le escribe a la Página o reacciona (solo con
`andrho.live.capture_reactions` = 1) queda como **Prospecto**
(`andrho_touch_prospects`), solo con nombre e ids que da Meta. Quien solo mira
el live no está disponible en la API de Meta. `andrho_link_psid` une el id de
comentarios con el de Messenger; `andrho_set_reach` guarda en el contacto el
medio preferido, el WhatsApp (solo si la persona escribió) y la fecha y canal
del aviso de datos. `andrho_people(live)` y `andrho_contacts()` alimentan el
panel. **Para llevarlo a los clientes que ya existen** no basta reiniciar el
contenedor: `andrho_core` 19.0.1.1.0 agrega campos a `res.partner` y la base
debe actualizarse (`-u`) antes de arrancar con la imagen nueva. Lo hace
`VPS/odoo/upgrade-client.sh` (ver `VPS/README.md`). andrho-api además corre
`UpgradeStale` al abrir En vivo, pero eso no sustituye el paso del VPS.

La migración `19.0.1.1.0` mueve el `psid` viejo (que era el id de
comentarios) a `commenter_id`.

No se instala al crear el ERP: el vendedor lo activa desde AndRho (POST
/live/setup). Menú y modelos pertenecen al grupo `group_live_sale`, que
AndRho da a todos los usuarios internos mientras la cuenta tiene la venta
en vivo activada y quita al apagarla (`andrho_set_enabled`). La palabra
para pedir en las publicaciones es `andrho.live.claim_word` ("mío"). Al entregar una tarjeta no se manda SMS (`skip_sms`): a los
compradores solo se les escribe por el Messenger del vendedor.

**Diseño mixto.** El dueño opera el live desde el panel de AndRho (conectar
la página, organizar, iniciar y terminar, seguir los comentarios y las
reservas, publicar lo que no se vendió). Aquí no hay pantallas para operar
el live: los lives y sus artículos son registros de solo lectura, y el
personal trabaja en **Reservas** (kanban y lista por estado) y en las
**Tarjetas de envío** (Esperando datos → Por preparar → Lista → Enviada →
Entregada; se imprimen aquí). Desde 19.0.1.2.0: `-u andrho_live_sale`.

**Ventas en Odoo y reporte (19.0.1.4.0).** Cada tarjeta lleva un pedido de
venta confirmado (`sale_stock`, nueva dependencia) con los artículos del
comprador, el precio del live y su descuento; la entrega del pedido reserva
el inventario. El botón "Reporte de ventas" del live (y el del panel) saca
el PDF con cada comprador, sus productos y totales. Flujo completo:
`andrho-founder/venta-en-vivo-facebook.md`.

**Pestañas Facebook y TikTok (19.0.1.3.0).** Los lives también se organizan
aquí: cada pestaña crea lives de su canal, con productos del inventario
(muestra la existencia; en rojo si no hay), nombre en el live automático
("Blusa roja 2") y el enlace. TikTok exige un enlace de tiktok.com para
marcarlo organizado y recuerda el último (la página del live de un vendedor
no cambia); por ahora solo guarda el live y sus productos, porque TikTok no
tiene API para leer los comentarios. En Facebook el enlace es opcional:
andrho-api adopta el live (le crea su sesión al listar los lives) y al tocar
"Empezar" en el panel encuentra el live al aire en la Página. Se editan
mientras se preparan; en vivo y terminados son de solo lectura.

### `andrho_social` (`addons/andrho_social`): Facebook e Instagram

Lo que AndRho publica en Meta, dónde y cuándo. andrho-api ejecuta lo que el
dueño aprueba en el panel y lo registra con `andrho_log`; Odoo nunca guarda
tokens de Meta ni habla con Meta. Se instala la primera vez que el dueño
acepta una sugerencia de Facebook.

| Modelo | Qué es |
|---|---|
| `andrho.social.post` | Una publicación en la página, en Instagram, una sincronización del catálogo o un anuncio de Marketplace: texto, productos, enlace, programada para, publicada, estado (Por publicar → Programada → Publicada / Falló). |
| `product.product` | `andrho_catalog_synced_at`: desde cuándo está en el catálogo de Meta. |

Menú **Redes sociales**: Publicaciones, **Marketplace** (los anuncios que
AndRho prepara: el personal o un Creator copia título, precio y texto en
Marketplace, pega el enlace y toca "Ya lo publiqué"; Meta no tiene API de
Marketplace para vendedores comunes) y Catálogo de Meta.

Métodos para andrho-api: `andrho_log(vals)`, `andrho_set_result(vals)`,
`andrho_marketplace_drafts(product_ids, suggestion_ref)` y
`product.product.andrho_mark_catalog_synced(product_ids)`.

### `andrho_workforce` (`addons/andrho_workforce`): personal en obra

Para constructoras y sitios sin computadora: el supervisor reporta por
WhatsApp a AndRho y aquí queda lo operativo.

| Modelo | Qué es |
|---|---|
| `hr.work.location` | Cada obra de AndRho (`andrho_site_ref`, `andrho_sync_site`). Las obras van aparte de las sucursales. |
| `hr.employee` | El trabajador con su código interno (`andrho_code`), su obra, quién lo dio de alta y cuándo. `andrho_find`, `andrho_upsert`, `andrho_terminate`. |
| `andrho.crew` | La cuadrilla: integrantes, dónde trabaja dentro de la obra, actividad, quién reportó y cuándo, con su historial (`andrho.crew.report`). `andrho_report`, `andrho_overview`. |

**Las fotos son datos personales:** solo viven en este ERP (`image_1920`). Al
dar de baja al trabajador (archivarlo, `andrho_terminate` o el asistente de
salida) se borran del empleado y de su contacto de trabajo. `andrho_photo`
dice si tiene la foto del supervisor (no el avatar que Odoo genera). No se
instala al crear el ERP: AndRho lo instala al activar Personal en obra.

`andrho_core` acepta `next` en el token de entrada: el buscador del panel
abre el ERP en esa pantalla (solo rutas `/odoo…` o `/report/…`).

El script de la VPS crea la base de datos, el administrador (el correo y nombre
del dueño en AndRho, así que no hay paso de "crear la cuenta" en el navegador),
la empresa, `andrho.sso_secret` y `andrho.dashboard_url`, y desinstala
`mail_bot`. La propuesta original sigue abajo; `tu_saas_core` es `andrho_core`.

---

## Propuesta técnica: MVP de Odoo Community (solo Inventario) como servicio gestionado

**Versión objetivo:** Odoo 19.0 Community (LGPLv3)
**Fecha:** 16 de octubre de 2026
**Alcance del MVP:** imagen Docker propia + aprovisionamiento automático por cliente + Inventario (`stock`) controlado por la plataforma externa.

---

## 1. Resumen

El MVP consiste en una imagen Docker de Odoo 19 Community con nuestros módulos propios incluidos. Cada cliente que se registra en nuestra plataforma recibe su propia base de datos de Odoo, con **solo Inventario** instalado, y su propio contenedor.

Nuestra plataforma externa (sign up, despliegue y monitoreo) es la **fuente de verdad** para usuarios, notificaciones y supervisión. Odoo queda como **motor de inventario**: guarda los datos y aplica la lógica de stock, pero no envía correos, no notifica a usuarios y no se comunica con servicios de Odoo S.A.

---

## 2. Qué instala realmente `stock` en Odoo 19

Dependencias declaradas en los manifiestos de la rama `19.0`:

| Módulo | Depende de |
|---|---|
| `stock` | `product`, `barcodes_gs1_nomenclature`, `digest` |
| `product` | `base`, **`mail`**, `uom` |
| `digest` | **`mail`**, `portal`, `resource` |
| `barcodes_gs1_nomenclature` | `barcodes`, `uom` |
| `barcodes` | `web` |
| `uom` | `base` |

Para el roadmap posterior:

| Módulo | Depende de |
|---|---|
| `point_of_sale` | `resource`, `stock_account`, `barcodes`, `html_editor`, `digest`, `phone_validation`, `partner_autocomplete`, `iot_base`, `google_address_autocomplete` |
| `stock_account` | `stock`, `account` (Contabilidad) |

**Conclusión:** Inventario funciona solo, sin Ventas, Compras ni Contabilidad. Pero **`mail` siempre se instala**, porque lo exigen `product` y `digest`.

---

## 3. El problema de `mail` y la decisión propuesta

### 3.1 Por qué no se puede quitar

`mail` no es solo "correo". Proporciona la clase `mail.thread`, de la que heredan los modelos centrales de Inventario: `product.template`, `stock.picking`, `stock.lot` y otros. Esa herencia aporta:

- **Chatter**: el historial de mensajes en cada formulario.
- **Tracking**: registro automático de cambios de campos (quién cambió qué y cuándo).
- **Actividades**: tareas asignadas con fecha de vencimiento.
- **Seguidores y notificaciones**: correos y avisos internos.
- **Discuss**: la app de mensajería interna y el bot (OdooBot).

Desinstalar `mail` desinstala `product` y, en cascada, `stock`. Hacer un fork del core para eliminarlo rompería cada actualización. **Quitarlo no es viable.**

### 3.2 Por qué no nos conviene tal como viene

Nuestra plataforma externa va a monitorear y gestionar cada instancia. Si `mail` queda con su comportamiento por defecto:

1. **Canales duplicados**: Odoo enviaría sus propias notificaciones y correos (invitaciones, actividades, resúmenes *digest*) en paralelo con los nuestros, con otra marca y otro tono.
2. **Correos fallidos acumulados**: sin servidor SMTP configurado, los correos quedan en cola como errores y la cola crece sin límite.
3. **Llamadas a Odoo S.A.**: `mail` incluye una tarea programada que contacta a los servidores de Odoo (*publisher warranty*). No queremos tráfico saliente que no controlamos.
4. **Interfaz con ruido**: el chatter, el ícono de actividades y Discuss compiten con la experiencia que queremos dar y con nuestra UI propia.
5. **Datos dispersos**: si los usuarios dejan notas en el chatter, parte de la operación queda dentro de Odoo y fuera de nuestro monitoreo.

### 3.3 Decisión: mantener `mail` instalado, pero neutralizado

Nuestro módulo base (`tu_saas_core`) apaga todo lo que `mail` hace **hacia afuera y hacia el usuario**, y conserva lo que nos sirve **hacia adentro**:

| Componente de `mail` | Decisión | Motivo |
|---|---|---|
| Envío de correos | **Apagar** | Las notificaciones las envía nuestra plataforma. |
| Cron de cola de correo | **Desactivar** | Evita acumular correos fallidos. |
| Cron *publisher warranty* | **Desactivar** | Sin tráfico hacia Odoo S.A. |
| Digest (resúmenes por correo) | **Desactivar** | Canal duplicado. |
| Invitación por correo al crear usuarios | **Suprimir** | Los usuarios se crean y avisan desde nuestra plataforma. |
| OdooBot (`mail_bot`) | **Desinstalar** | Es `auto_install`, se puede quitar sin romper nada. |
| Discuss (menú) | **Ocultar** | Mensajería fuera de alcance. |
| Chatter y actividades en la UI | **Ocultar** | Interfaz limpia; se reemplaza en la fase de UI nueva. |
| **Tracking de cambios** | **Conservar** | Es un registro de auditoría gratuito que nuestra plataforma puede leer. |

El tracking es la pieza que convierte a `mail` de problema en ventaja: cada cambio de estado en una transferencia o de campo en un producto queda en `mail.tracking.value`, y nuestra plataforma lo puede consultar por API como log de auditoría.

---

## 4. Integración con la plataforma externa

La plataforma necesita tres cosas de cada instancia: **crearla**, **controlarla** y **enterarse de lo que pasa**.

### 4.1 Crear (aprovisionamiento)

Flujo disparado al completar el sign up:

1. Plataforma genera `tenant_id`, subdominio y credenciales.
2. Crea la base de datos del cliente con los módulos elegidos (en el MVP: `stock` + `tu_saas_core`).
3. Crea un usuario técnico de integración con API key.
4. Levanta el contenedor de servicio del cliente con su `db-filter`.
5. Configura el proxy inverso para el subdominio.
6. Ejecuta un health check y marca la instancia como activa.

### 4.2 Controlar (API)

Odoo 19 incluye la nueva **API JSON-2** (`/json/2/<modelo>/<método>`) con autenticación por API key. Es la que debe usar la plataforma; XML-RPC y JSON-RPC clásicos quedaron marcados como obsoletos.

Usos típicos: crear usuarios, leer niveles de stock, leer movimientos y consultar el log de tracking.

> Al crear usuarios por API, pasar el contexto `{"no_reset_password": true}` para que Odoo no envíe la invitación por correo.

### 4.3 Enterarse (eventos)

Dos mecanismos, del más simple al más reactivo:

- **Polling**: la plataforma consulta periódicamente `stock.move`, `stock.picking` y `mail.tracking.value` filtrando por `write_date`. Simple y suficiente para el MVP.
- **Webhooks**: el módulo `base_automation` (Community) permite reglas de automatización con la acción *Enviar notificación por webhook*. Nuestro módulo puede crear reglas que envían un POST a la plataforma cuando, por ejemplo, una transferencia pasa a `done` o un producto baja de su stock mínimo.

**Recomendación:** polling en el MVP, webhooks en cuanto la plataforma tenga el endpoint listo.

### 4.4 Salud de la instancia

- `GET /web/health` para saber si el contenedor responde.
- Métricas del contenedor (CPU, RAM) desde el orquestador.
- Una tarea programada propia en Odoo que reporte un *heartbeat* a la plataforma (opcional).

---

## 5. Arquitectura del MVP

```
┌─────────────────────────────┐
│   Plataforma externa        │  sign up · facturación · monitoreo · notificaciones
│   (backend propio)          │
└──────┬───────────────┬──────┘
       │ aprovisiona   │ API JSON-2 / webhooks
       ▼               ▼
┌─────────────────────────────┐
│ Proxy inverso (Traefik/Nginx)│  cliente1.tudominio.com → contenedor cliente1
└──────┬──────────────────────┘
       ▼
┌──────────────┐ ┌──────────────┐
│ odoo-cliente1│ │ odoo-cliente2│  misma imagen: mi-odoo:19.0
└──────┬───────┘ └──────┬───────┘
       └───────┬────────┘
               ▼
       ┌──────────────┐
       │  PostgreSQL  │  una base de datos por cliente
       └──────────────┘
```

Un contenedor por cliente es lo más simple para el MVP. Si el número de clientes crece mucho, se puede migrar a un grupo de contenedores compartidos con `dbfilter = ^%d$` sin cambiar la imagen.

---

## 6. Implementación

### 6.1 Estructura del repositorio

```
odoo-saas/
├── Dockerfile
├── odoo.conf
├── scripts/
│   └── provision_tenant.sh
└── addons/
    └── tu_saas_core/
        ├── __init__.py
        ├── __manifest__.py
        ├── hooks.py
        ├── data/
        │   └── ir_config_parameter.xml
        └── static/src/
            ├── scss/hide_mail.scss
            └── js/systray_cleanup.js
```

### 6.2 Dockerfile

```dockerfile
FROM odoo:19.0
USER root
COPY ./addons /mnt/extra-addons
COPY ./odoo.conf /etc/odoo/odoo.conf
USER odoo
```

### 6.3 odoo.conf

```ini
[options]
addons_path = /mnt/extra-addons,/usr/lib/python3/dist-packages/odoo/addons
list_db = False
proxy_mode = True
without_demo = all
; contraseña maestra inyectada por el orquestador, nunca en el repo
admin_passwd = ${ODOO_MASTER_PASSWORD}
```

> La imagen oficial no expande variables dentro de `odoo.conf`. Inyectar `admin_passwd` en el arranque (plantilla con `envsubst` o parámetro `--admin-passwd`) desde el orquestador.

### 6.4 Módulo `tu_saas_core`

**`__manifest__.py`**

```python
{
    "name": "SaaS Core",
    "version": "19.0.1.0.0",
    "license": "LGPL-3",
    "depends": ["stock", "base_automation"],
    "data": ["data/ir_config_parameter.xml"],
    "assets": {
        "web.assets_backend": [
            "tu_saas_core/static/src/scss/hide_mail.scss",
            "tu_saas_core/static/src/js/systray_cleanup.js",
        ],
    },
    "post_init_hook": "post_init_hook",
    "installable": True,
}
```

**`__init__.py`**

```python
from .hooks import post_init_hook
```

**`hooks.py`**: desactiva lo que sale de la instancia.

```python
CRONS_TO_DISABLE = [
    "mail.ir_cron_mail_scheduler_action",        # cola de correo saliente
    "mail.ir_cron_module_update_notification",   # publisher warranty (Odoo S.A.)
    "digest.ir_cron_digest_scheduler_action",    # resúmenes digest
]

MENUS_TO_HIDE = [
    "mail.menu_root_discuss",
]


def post_init_hook(env):
    for xmlid in CRONS_TO_DISABLE:
        cron = env.ref(xmlid, raise_if_not_found=False)
        if cron:
            cron.active = False

    for xmlid in MENUS_TO_HIDE:
        menu = env.ref(xmlid, raise_if_not_found=False)
        if menu:
            menu.active = False

    env["digest.digest"].search([]).write({"state": "deactivated"})

    bot = env["ir.module.module"].search(
        [("name", "=", "mail_bot"), ("state", "=", "installed")]
    )
    if bot:
        bot.button_immediate_uninstall()
```

> Los identificadores XML de crons y menús deben verificarse contra el código de la rama 19.0 durante la fase de validación. El `raise_if_not_found=False` evita que la instalación falle si alguno cambió de nombre.

**`data/ir_config_parameter.xml`**: evita que Odoo use direcciones propias como remitente o *catchall*.

```xml
<odoo>
    <record id="param_catchall_domain" model="ir.config_parameter">
        <field name="key">mail.catchall.domain</field>
        <field name="value"></field>
    </record>
</odoo>
```

**`static/src/scss/hide_mail.scss`**: oculta el chatter mientras llega la UI nueva.

```scss
// Verificar el selector del contenedor de chatter en 19.0
.o-mail-Form-chatter {
    display: none !important;
}
```

**`static/src/js/systray_cleanup.js`**: quita los íconos de mensajería y actividades de la barra superior.

```javascript
import { registry } from "@web/core/registry";

const systray = registry.category("systray");
// Verificar las claves exactas en 19.0 con registry.category("systray").getEntries()
for (const key of ["mail.messaging_menu", "mail.activity_menu"]) {
    if (systray.contains(key)) {
        systray.remove(key);
    }
}
```

> Ocultar por CSS/JS es la solución rápida para el MVP. En la fase de UI nueva, el chatter se elimina directamente en el renderizado de formularios.

### 6.5 Script de aprovisionamiento

```bash
#!/usr/bin/env bash
# Uso: provision_tenant.sh <tenant_id> <modulos_separados_por_coma>
set -euo pipefail

TENANT="$1"
MODULES="${2:-stock}"
DB="t_${TENANT}"
IMAGE="mi-odoo:19.0"
NETWORK="saas"

# 1. Crear base de datos e instalar módulos
docker run --rm --network "$NETWORK" \
  -e HOST=postgres -e USER=odoo -e PASSWORD="$PG_PASSWORD" \
  "$IMAGE" \
  odoo -d "$DB" -i "${MODULES},tu_saas_core" \
       --without-demo=all --stop-after-init

# 2. Levantar el contenedor de servicio del cliente
docker run -d --name "odoo-${TENANT}" --network "$NETWORK" \
  -e HOST=postgres -e USER=odoo -e PASSWORD="$PG_PASSWORD" \
  --label "traefik.enable=true" \
  --label "traefik.http.routers.${TENANT}.rule=Host(\`${TENANT}.tudominio.com\`)" \
  "$IMAGE" \
  odoo --db-filter="^${DB}\$" --proxy-mode

# 3. Health check
for i in {1..30}; do
  if docker exec "odoo-${TENANT}" curl -fs http://localhost:8069/web/health >/dev/null; then
    echo "OK ${TENANT}"; exit 0
  fi
  sleep 2
done
echo "FALLO health check ${TENANT}" >&2; exit 1
```

La creación del usuario de integración y su API key se hace en un paso posterior, desde la plataforma, con un `odoo shell` o por API usando el usuario administrador inicial.

---

## 7. Pasos a seguir

### Fase 0 · Decisiones (1–2 días)
- [ ] Confirmar Odoo 19.0 como versión fija del producto.
- [ ] Elegir orquestador para el MVP (Docker + Traefik, o Kubernetes si ya existe).
- [ ] Definir esquema de nombres: `tenant_id`, base de datos, subdominio.
- [ ] Decidir mecanismo de eventos inicial: polling (recomendado) o webhooks.

### Fase 1 · Imagen base (2–3 días)
- [ ] Crear repo con Dockerfile y `odoo.conf`.
- [ ] Construir la imagen y levantar una instancia manual con solo `stock`.
- [ ] Listar todos los módulos que quedaron instalados y documentarlo.

### Fase 2 · Módulo `tu_saas_core` (3–5 días)
- [ ] Implementar el hook de neutralización de `mail`.
- [ ] Verificar los identificadores XML de crons, menús y systray en 19.0.
- [ ] Ocultar chatter, actividades y Discuss.
- [ ] Desinstalar `mail_bot`.
- [ ] Prueba: operar una semana simulada (recepciones, entregas, ajustes) y confirmar que **no se crea ningún registro en `mail.mail`** y que no hay tráfico saliente.
- [ ] Prueba: confirmar que el tracking sigue registrando cambios en `mail.tracking.value`.

### Fase 3 · Aprovisionamiento automático (4–6 días)
- [ ] Script o servicio de aprovisionamiento llamado desde el backend.
- [ ] Creación del usuario de integración y API key por cliente, guardada en el gestor de secretos de la plataforma.
- [ ] Configuración automática del subdominio en el proxy.
- [ ] Health check y cambio de estado del tenant en la plataforma.
- [ ] Flujo inverso: suspender y eliminar un tenant (contenedor + base de datos + respaldo final).

### Fase 4 · Integración de monitoreo (4–6 días)
- [ ] Cliente de la API JSON-2 en la plataforma.
- [ ] Polling de movimientos de stock y log de tracking.
- [ ] Alertas de stock mínimo generadas por la plataforma.
- [ ] Respaldos automáticos por base de datos (`pg_dump` + filestore).

### Fase 5 · Validación del MVP (2–3 días)
- [ ] Prueba de punta a punta: sign up → instancia activa → operación → datos visibles en la plataforma.
- [ ] Prueba de carga: N tenants simultáneos en el mismo host; medir RAM por contenedor.
- [ ] Prueba de actualización: aplicar un cambio en `tu_saas_core` y actualizar todos los tenants (`-u tu_saas_core`).

**Estimación total del MVP:** 3–5 semanas para una persona, según el estado actual de la plataforma externa.

---

## 8. Fuera del MVP (siguientes fases)

| Fase | Contenido | Nota técnica |
|---|---|---|
| UI propia | Interfaz con estética tecnológica, sin apariencia de Odoo | Módulo de tema que sobrescribe SCSS y plantillas OWL vía `web.assets_backend`. No hacer fork de `web`. Aquí se elimina el chatter de raíz. |
| Branding | Nombre, logo y favicon propios | Community es LGPLv3 y se puede modificar, pero "Odoo" es marca registrada: no usarla en el producto. |
| POS | Punto de venta con fichas en markdown y comparativas por categoría | `point_of_sale` instala Contabilidad (`account`) vía `stock_account`. |
| POS · dependencias externas | — | `partner_autocomplete` y `google_address_autocomplete` llaman a servicios externos (IAP de Odoo, Google). Habrá que neutralizarlos igual que `mail`. |
| Módulos a la carta | Selección de módulos según las necesidades del sign up | Una sola imagen con todos los módulos; cada base de datos instala solo los suyos. |

---

## 9. Riesgos

| Riesgo | Mitigación |
|---|---|
| Un módulo futuro reactiva correos o crons de `mail` | Prueba automática en CI: tras instalar cualquier combinación de módulos, verificar que no hay crons de correo activos ni registros en `mail.mail`. |
| Los selectores CSS/JS cambian entre versiones | Fijar la versión 19.0 y revisar `tu_saas_core` en cada migración. |
| Consumo de RAM con muchos tenants | Medir en Fase 5 y tener lista la migración a contenedores compartidos con `dbfilter`. |
| Usuarios crean usuarios desde la UI de Odoo y se envían invitaciones | Restringir la gestión de usuarios a la plataforma (quitar permisos de administración de usuarios al administrador del cliente). |
