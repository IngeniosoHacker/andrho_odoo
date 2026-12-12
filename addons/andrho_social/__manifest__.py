{
    "name": "AndRho Redes sociales",
    "summary": "Lo que AndRho publica en Facebook e Instagram, el catálogo de Meta y los anuncios de Marketplace por publicar",
    "version": "19.0.1.0.0",
    "license": "LGPL-3",
    "author": "AndRho",
    "category": "Marketing",
    # andrho-api talks to Meta (tokens never come here) and records each
    # action through andrho_log; the staff works the Marketplace drafts
    # here. Installed the first time the owner accepts a Facebook suggestion.
    "depends": ["product", "stock", "andrho_core"],
    "data": [
        "security/ir.model.access.csv",
        "views/social_post_views.xml",
        "views/product_views.xml",
        "views/menus.xml",
    ],
    "installable": True,
    "application": True,
    "auto_install": False,
}
