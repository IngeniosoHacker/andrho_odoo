# 19.0.1.3.0: ERPs created before ran in English. Same as a new install:
# es_GT active with its translations and everyone's language.
from odoo import api, SUPERUSER_ID

from odoo.addons.andrho_core.hooks import set_spanish


def migrate(cr, version):
    set_spanish(api.Environment(cr, SUPERUSER_ID, {}))
