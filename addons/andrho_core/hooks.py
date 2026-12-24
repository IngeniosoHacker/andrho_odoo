# What mail does towards the outside and the user is switched off: AndRho's
# platform sends the notifications and watches the instance. Field tracking
# (mail.tracking.value) stays: it's the audit log AndRho reads.

CRONS_TO_DISABLE = [
    "mail.ir_cron_mail_scheduler_action",       # outgoing mail queue
    "mail.ir_cron_module_update_notification",  # publisher warranty (Odoo S.A.)
    "digest.ir_cron_digest_scheduler_action",   # digest emails
]

MENUS_TO_HIDE = [
    "mail.menu_root_discuss",
]

# Every AndRho ERP speaks Guatemalan Spanish (Odoo loads es, then es_419,
# then es_GT) in Guatemala's time zone. Modules installed later get their
# Spanish too: Odoo loads the terms of every active language on install.
LANG = "es_GT"
TZ = "America/Guatemala"


def set_spanish(env):
    """Activates es_GT with its translations and makes it everyone's
    language: users, companies, and the default for new contacts. Time zone
    only where none was set."""
    env["res.lang"]._activate_lang(LANG)
    env["ir.module.module"].search([("state", "=", "installed")])._update_translations([LANG])
    env["ir.default"].set("res.partner", "lang", LANG)
    env["ir.default"].set("res.partner", "tz", TZ)
    users = env["res.users"].with_context(active_test=False).search([])
    users.write({"lang": LANG})
    users.filtered(lambda u: not u.tz).write({"tz": TZ})
    env["res.company"].search([]).partner_id.write({"lang": LANG})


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

    set_spanish(env)
