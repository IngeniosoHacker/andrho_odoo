# 19.0.1.2.0: everyone used to land on Inventario's overview; now they land
# on AndRho's home (the modules as cards). Only users still on the old
# default (or none) move: a home someone chose stays.


def migrate(cr, version):
    cr.execute(
        """
        UPDATE res_users u
           SET action_id = (SELECT res_id FROM ir_model_data
                             WHERE module = 'andrho_core' AND name = 'action_andrho_home')
         WHERE u.share IS NOT TRUE
           AND (u.action_id IS NULL
                OR u.action_id = (SELECT res_id FROM ir_model_data
                                   WHERE module = 'stock' AND name = 'stock_picking_type_action'))
        """
    )
