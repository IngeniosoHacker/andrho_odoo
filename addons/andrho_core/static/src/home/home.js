import { Component } from "@odoo/owl";
import { registry } from "@web/core/registry";
import { useService } from "@web/core/utils/hooks";
import { user } from "@web/core/user";
import { session } from "@web/session";

// Each module in the client's words: a Spanish name (client ERPs run in
// English) and what it's for. Keyed by the xmlid of the module's root menu;
// a module that isn't here shows Odoo's name and no description.
const CARDS = {
    "stock.menu_stock_root": ["Inventario", "Existencias, entradas, salidas y transferencias."],
    "sale.sale_menu_root": ["Ventas", "Cotizaciones y pedidos de venta."],
    "point_of_sale.menu_point_root": ["Punto de venta", "La caja de tu local: cobra y descuenta inventario."],
    "account.menu_finance": ["Facturación", "Facturas, pagos y contabilidad."],
    "purchase.menu_purchase_root": ["Compras", "Pedidos a tus proveedores."],
    "contacts.menu_contacts": ["Contactos", "Clientes, proveedores y prospectos."],
    "crm.crm_menu_root": ["CRM", "Oportunidades de venta y seguimiento."],
    "hr.menu_hr_root": ["Personal", "Tu equipo, cuadrillas y personal por obra."],
    "mrp.menu_mrp_root": ["Fabricación", "Producción, recetas y órdenes de fabricación."],
    "project.menu_main_pm": ["Proyectos", "Proyectos y tareas."],
    "website.menu_website_configuration": ["Sitio web", "Tu sitio web."],
    "spreadsheet_dashboard.spreadsheet_dashboard_menu_root": ["Tableros", "Tus números en tableros listos para revisar."],
    "andrho_live_sale.menu_live_root": ["Venta en vivo", "Reservas y tarjetas de envío de tus lives."],
    "andrho_social.menu_social_root": ["Redes sociales", "Publicaciones y catálogo de Facebook e Instagram."],
    "base.menu_administration": ["Ajustes", "Configuración del ERP."],
};
// Not cards: this home itself, and what clients don't use (AndRho installs
// the modules; messaging is off, see hooks.py).
const HIDDEN = new Set([
    "andrho_core.menu_andrho_home",
    "base.menu_management",
    "base.menu_tests",
    "mail.menu_root_discuss",
    "utm.menu_link_tracker_root",
]);
// Settings goes last: it's the least visited.
const LAST = "base.menu_administration";

export class AndrhoHome extends Component {
    static template = "andrho_core.Home";
    static props = ["*"];

    setup() {
        this.menus = useService("menu");
        this.userName = (user.name || "").split(" ")[0];
        this.dashboardUrl = session.andrho_dashboard_url;
    }

    get apps() {
        const apps = this.menus.getApps().filter((a) => !HIDDEN.has(a.xmlid));
        return [...apps.filter((a) => a.xmlid !== LAST), ...apps.filter((a) => a.xmlid === LAST)].map((a) => {
            const [name, about] = CARDS[a.xmlid] || [a.name, ""];
            return { app: a, name, about };
        });
    }

    open(app) {
        this.menus.selectMenu(app);
    }
}

registry.category("actions").add("andrho_home", AndrhoHome);
