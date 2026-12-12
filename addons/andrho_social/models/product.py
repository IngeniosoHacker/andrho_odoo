from odoo import api, fields, models


class ProductProduct(models.Model):
    _inherit = "product.product"

    andrho_catalog_synced_at = fields.Datetime(
        "En el catálogo de Meta desde", readonly=True, copy=False,
        help="Cuándo AndRho lo copió al catálogo de Facebook e Instagram por última vez.",
    )

    @api.model
    def andrho_mark_catalog_synced(self, product_ids):
        self.browse(product_ids).exists().write({"andrho_catalog_synced_at": fields.Datetime.now()})
        return True
