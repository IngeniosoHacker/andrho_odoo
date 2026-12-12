"""What AndRho published on Meta, where and when.

andrho-api executes the actions the owner approves in AndRho's panel
(posts on the Page and Instagram, the catalog) and records each one here
with ``andrho_log``. Marketplace has no API for regular sellers: AndRho
prepares the listing here (``andrho_marketplace_drafts``) and a person
copies it into Marketplace and marks it published.

States:
  draft      a Marketplace listing waiting for someone to publish it
  scheduled  approved for later (Meta or AndRho publishes it when due)
  published  out on the channel
  failed     Meta refused it (see Error)
"""
from odoo import api, fields, models
from odoo.exceptions import UserError

CHANNELS = [
    ("facebook", "Página de Facebook"),
    ("instagram", "Instagram"),
    ("catalog", "Catálogo de Meta"),
    ("marketplace", "Marketplace"),
]
KINDS = [
    ("post", "Publicación"),
    ("scheduled", "Publicación programada"),
    ("catalog_sync", "Sincronización del catálogo"),
    ("marketplace_draft", "Anuncio de Marketplace"),
]
STATES = [
    ("draft", "Por publicar"),
    ("scheduled", "Programada"),
    ("published", "Publicada"),
    ("failed", "Falló"),
]
LOG_FIELDS = {"channel", "kind", "state", "caption", "title", "price", "external_id", "url",
              "scheduled_at", "published_at", "suggestion_ref", "page_ref", "error"}


class SocialPost(models.Model):
    _name = "andrho.social.post"
    _description = "Publicación en redes sociales"
    _order = "create_date desc, id desc"

    name = fields.Char("Publicación", compute="_compute_name", store=True)
    channel = fields.Selection(CHANNELS, "Dónde", required=True, index=True)
    kind = fields.Selection(KINDS, "Qué", required=True, default="post")
    state = fields.Selection(STATES, "Estado", required=True, default="published", index=True)
    title = fields.Char("Título")
    price = fields.Float("Precio")
    caption = fields.Text("Texto")
    product_ids = fields.Many2many("product.product", string="Productos")
    image_128 = fields.Image(related="product_ids.image_128", string="Foto")
    external_id = fields.Char("ID en Meta", readonly=True)
    url = fields.Char("Enlace")
    scheduled_at = fields.Datetime("Programada para")
    published_at = fields.Datetime("Publicada")
    published_by = fields.Many2one("res.users", "Publicó", readonly=True)
    suggestion_ref = fields.Char("Sugerencia de AndRho", readonly=True)
    page_ref = fields.Char("Página", readonly=True)
    error = fields.Char("Error", readonly=True)

    @api.depends("channel", "title", "product_ids")
    def _compute_name(self):
        labels = dict(CHANNELS)
        for p in self:
            what = p.title or ", ".join(p.product_ids[:3].mapped("name"))
            p.name = " · ".join(x for x in [labels.get(p.channel), what] if x)

    # -- andrho-api -------------------------------------------------------

    @api.model
    def andrho_log(self, vals):
        """Records one action AndRho executed; returns its id."""
        clean = {k: v for k, v in vals.items() if k in LOG_FIELDS and v not in (None, "")}
        if vals.get("product_ids"):
            clean["product_ids"] = [(6, 0, list(vals["product_ids"]))]
        return self.create(clean).id

    def andrho_set_result(self, vals):
        self.write({k: v for k, v in vals.items() if k in LOG_FIELDS})
        return True

    @api.model
    def andrho_marketplace_drafts(self, product_ids, suggestion_ref=None):
        """One Marketplace listing per product, ready to copy."""
        ids = []
        for product in self.env["product.product"].browse(product_ids).exists():
            text = (product.description_sale or "").strip() or product.name
            ids.append(self.create({
                "channel": "marketplace", "kind": "marketplace_draft", "state": "draft",
                "title": product.name[:100], "price": product.list_price,
                "caption": "%s\n\nPrecio: Q%.2f" % (text, product.list_price),
                "product_ids": [(6, 0, [product.id])], "suggestion_ref": suggestion_ref or False,
            }).id)
        return ids

    # -- the staff --------------------------------------------------------

    def action_mark_published(self):
        for p in self:
            if p.state != "draft":
                raise UserError("Solo se marca como publicado un anuncio que estaba por publicar.")
        self.write({"state": "published", "published_at": fields.Datetime.now(), "published_by": self.env.uid})
        return True

    def action_back_to_draft(self):
        self.filtered(lambda p: p.channel == "marketplace").write({"state": "draft", "published_at": False, "published_by": False})
        return True
