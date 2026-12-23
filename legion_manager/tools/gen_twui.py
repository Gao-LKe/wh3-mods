"""生成军团管理自定义 UI 模板（WH3 twui v142，全量 27 套独立 UUID）。

用法：
    uv run --no-project python tools/gen_twui.py
输出：
    src/ui/legion_manager/*.twui.xml
"""

import os
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
OUT_DIR = os.path.normpath(os.path.join(HERE, "..", "src", "ui", "legion_manager"))


def uid():
    h = uuid.uuid4().hex.upper()
    return "%s-%s-%s-%s" % (h[0:8], h[8:12], h[12:16], h[16:32])


ROOT_TMPL = """\t\t<root this="{root}" id="root" uniqueguid="{root}" tooltipslocalised="true"
\t\t\tcurrentstate="{state}" defaultstate="{state}">
\t\t\t<states>
\t\t\t\t<newstate this="{state}" name="NewState" uniqueguid="{state}"
\t\t\t\t\twidth="1600" height="900" interactive="false"/>
\t\t\t</states>
\t\t</root>"""


def root_block():
    r = uid()
    s = uid()
    return r, s, ROOT_TMPL.format(root=r, state=s)


def component_text(size, colour, align="Left", cat="body_12", offset=None):
    off = ""
    if offset:
        off = '\n\t\t\t\t\ttextxoffset="%s"' % offset
    return (
        '\t\t\t\t\t<component_text\n'
        '\t\t\t\t\t\ttext=""\n'
        '\t\t\t\t\t\ttextvalign="Center"\n'
        '\t\t\t\t\t\ttexthalign="%s"%s\n'
        '\t\t\t\t\t\ttexthbehaviour="Never split"\n'
        '\t\t\t\t\t\tfont_m_size="%d"\n'
        '\t\t\t\t\t\tfont_m_colour="%s"\n'
        '\t\t\t\t\t\tfont_m_leading="3"\n'
        '\t\t\t\t\t\tfontcat_name="%s"/>'
    ) % (align, off, size, colour, cat)


def wrap_layout(root, elem_id, comp, comp_xml, root_xml):
    return (
        '<?xml version="1.0"?>\n'
        '<layout version="142" comment="" precache_condition="">\n'
        '\t<hierarchy>\n'
        '\t\t<root this="%s">\n'
        '\t\t\t<%s this="%s"/>\n'
        '\t\t</root>\n'
        '\t</hierarchy>\n'
        '\t<components>\n'
        '%s\n'
        '%s\n'
        '\t</components>\n'
        '</layout>\n'
    ) % (root, elem_id, comp, comp_xml, root_xml)


def write(name, content):
    os.makedirs(OUT_DIR, exist_ok=True)
    with open(os.path.join(OUT_DIR, name), "w", encoding="utf-8", newline="\n") as f:
        f.write(content)


# ---------------- 单图静态模板（panel / header / footer / subrow_commander / bar_fill / pill / divider / icon） ----------------

def gen_image_static(filename, elem_id, width, height, imagepath, colour="#FFFFFFFF",
                     interactive=False, margin=None, text_spec=None):
    root, _, root_xml = root_block()
    comp = uid()
    state = uid()
    ci = uid()
    img = uid()
    margin_attr = (' tile="false" margin="%s"' % margin) if margin else ""
    inter = "true" if interactive else "false"
    text_block = ""
    if text_spec is not None:
        text_block = "\n" + component_text(*text_spec)
    comp_xml = (
        '\t\t<{elem} this="{comp}" id="{elem}" priority="120" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{comp}" currentstate="{st}" defaultstate="{st}">\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{ci}" uniqueguid="{ci}" imagepath="{path}"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<active this="{st}" name="active" uniqueguid="{st}" width="{w}" height="{h}" interactive="{inter}">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="{img}" uniqueguid="{img}" componentimage="{ci}" width="{w}" height="{h}" colour="{col}" dockpoint="Center" canresizeheight="true" canresizewidth="true"{m}/>\n'
        '\t\t\t\t\t</imagemetrics>{txt}\n'
        '\t\t\t\t</active>\n'
        '\t\t\t</states>\n'
        '\t\t</{elem}>'
    ).format(
        elem=elem_id, comp=comp, st=state, ci=ci, path=imagepath,
        w=width, h=height, inter=inter, img=img, col=colour, m=margin_attr, txt=text_block,
    )
    write(filename, wrap_layout(root, elem_id, comp, comp_xml, root_xml))


def gen_double_rect_static(filename, elem_id, width, height, outer_col, inner_col, clipchildren=False):
    root, _, root_xml = root_block()
    comp = uid()
    state = uid()
    ci = uid()
    img_o = uid()
    img_i = uid()
    clip_attr = ' clipchildren="true"' if clipchildren else ""
    comp_xml = (
        '\t\t<{elem} this="{comp}" id="{elem}" priority="120"{clip} tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{comp}" currentstate="{st}" defaultstate="{st}">\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{ci}" uniqueguid="{ci}" imagepath="ui/skins/default/1x1_blank_white.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<active this="{st}" name="active" uniqueguid="{st}" width="{w}" height="{h}" interactive="false">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="{io}" uniqueguid="{io}" componentimage="{ci}" width="{w}" height="{h}" colour="{oc}" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t\t<image this="{ii}" uniqueguid="{ii}" componentimage="{ci}" width="{iw}" height="{ih}" colour="{ic}" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '\t\t\t\t</active>\n'
        '\t\t\t</states>\n'
        '\t\t</{elem}>'
    ).format(
        elem=elem_id, comp=comp, clip=clip_attr, st=state, ci=ci, w=width, h=height,
        io=img_o, ii=img_i, iw=width - 2, ih=height - 2, oc=outer_col, ic=inner_col,
    )
    write(filename, wrap_layout(root, elem_id, comp, comp_xml, root_xml))


# ---------------- 有状态双层矩形按钮控件 ----------------

def gen_stateful(filename, elem_id, width, height, states, align="Center", offset="8.00,8.00",
                 font_size=12, fontcat="body_12", border_px=1):
    root, _, root_xml = root_block()
    comp = uid()
    ci = uid()
    parts = []
    first_state = uid()
    inset = border_px * 2
    for idx, (name, outer, inner, tc, disabled) in enumerate(states):
        st = first_state if idx == 0 else uid()
        dis = ' disabled="true"' if disabled else ""
        metrics = ""
        if outer is not None and inner is not None:
            img_o = uid()
            img_i = uid()
            metrics = (
                '\t\t\t\t\t<imagemetrics>\n'
                '\t\t\t\t\t\t<image this="{io}" uniqueguid="{io}" componentimage="{ci}" width="{w}" height="{h}" colour="{outer}" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
                '\t\t\t\t\t\t<image this="{ii}" uniqueguid="{ii}" componentimage="{ci}" width="{iw}" height="{ih}" colour="{inner}" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
                '\t\t\t\t\t</imagemetrics>\n'
            ).format(io=img_o, ii=img_i, ci=ci, w=width, h=height, iw=width - inset, ih=height - inset,
                     outer=outer, inner=inner)
        parts.append(
            '\t\t\t\t<{name} this="{st}" name="{name}" uniqueguid="{st}" width="{w}" height="{h}" interactive="true"{dis}>\n'
            '{metrics}'
            '{text}\n'
            '\t\t\t\t</{name}>'.format(
                name=name, st=st, w=width, h=height, dis=dis, metrics=metrics,
                text=component_text(font_size, tc, align, fontcat, offset),
            )
        )
    comp_xml = (
        '\t\t<{elem} this="{comp}" id="{elem}" priority="120" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{comp}" currentstate="{first}" defaultstate="{first}">\n'
        '\t\t\t<callbackwithcontextlist>\n'
        '\t\t\t\t<callback_with_context callback_id="Button"/>\n'
        '\t\t\t</callbackwithcontextlist>\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{ci}" uniqueguid="{ci}" imagepath="ui/skins/default/1x1_blank_white.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '{states}\n'
        '\t\t\t</states>\n'
        '\t\t</{elem}>'
    ).format(elem=elem_id, comp=comp, first=first_state, ci=ci, states="\n".join(parts))
    write(filename, wrap_layout(root, elem_id, comp, comp_xml, root_xml))


def gen_row():
    """军团折叠父条：使用 9-slice 暗金左锚条贴图（普通态 / 悬停态）。"""
    root, _, root_xml = root_block()
    comp = uid()
    ci_norm = uid()
    ci_hov = uid()
    first_state = uid()
    state_defs = [
        ("active", ci_norm, "#F4E9D0FF", False),
        ("hover", ci_hov, "#FFF4DCFF", False),
        ("down", ci_norm, "#E8DEC8FF", False),
        ("down_off", ci_norm, "#E8DEC8FF", False),
        ("inactive", ci_norm, "#817969FF", True),
        ("selected", ci_hov, "#FFE2A3FF", False),
        ("selected_hover", ci_hov, "#FFF0CAFF", False),
        ("selected_down", ci_hov, "#FFE2A3FF", False),
        ("selected_down_off", ci_hov, "#FFE2A3FF", False),
    ]
    parts = []
    for idx, (name, ci_use, tc, disabled) in enumerate(state_defs):
        st = first_state if idx == 0 else uid()
        img = uid()
        dis = ' disabled="true"' if disabled else ""
        parts.append(
            '\t\t\t\t<{name} this="{st}" name="{name}" uniqueguid="{st}" width="960" height="48" interactive="true"{dis}>\n'
            '\t\t\t\t\t<imagemetrics>\n'
            '\t\t\t\t\t\t<image this="{img}" uniqueguid="{img}" componentimage="{ci}" width="960" height="48" colour="#FFFFFFFF" dockpoint="Center" canresizeheight="true" canresizewidth="true" tile="false" margin="8.00,12.00,8.00,12.00"/>\n'
            '\t\t\t\t\t</imagemetrics>\n'
            '{text}\n'
            '\t\t\t\t</{name}>'.format(
                name=name, st=st, img=img, ci=ci_use, dis=dis,
                text=component_text(13, tc, "Left", "body_12", "10.00,10.00"),
            )
        )
    comp_xml = (
        '\t\t<legion_mg_row this="{comp}" id="legion_mg_row" priority="120" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{comp}" currentstate="{first}" defaultstate="{first}">\n'
        '\t\t\t<callbackwithcontextlist>\n'
        '\t\t\t\t<callback_with_context callback_id="Button"/>\n'
        '\t\t\t</callbackwithcontextlist>\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{cn}" uniqueguid="{cn}" imagepath="ui/skins/default/legion_manager_legion_bar.png"/>\n'
        '\t\t\t\t<component_image this="{ch}" uniqueguid="{ch}" imagepath="ui/skins/default/legion_manager_legion_bar_hover.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '{states}\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_row>'
    ).format(comp=comp, first=first_state, cn=ci_norm, ch=ci_hov, states="\n".join(parts))
    write("row.twui.xml", wrap_layout(root, "legion_mg_row", comp, comp_xml, root_xml))


def gen_subrow():
    """军队/散列卡片：9-slice 贴图 + transitionmap 悬停淡入淡出（四边血红内晕染）。"""
    root, _, root_xml = root_block()
    comp = uid()
    ci_norm = uid()
    ci_hov = uid()
    st_active = uid()
    st_hover = uid()
    st_down = uid()
    st_down_off = uid()
    st_inactive = uid()
    st_selected = uid()
    st_sel_hover = uid()
    st_sel_down = uid()
    st_sel_down_off = uid()

    def make_state(name, st_id, hov_col, tc, disabled=False, trans_xml=""):
        img_n = uid()
        img_h = uid()
        dis = ' disabled="true"' if disabled else ""
        return (
            '\t\t\t\t<{name} this="{st}" name="{name}" uniqueguid="{st}" width="944" height="126" interactive="true"{dis}>\n'
            '\t\t\t\t\t<imagemetrics>\n'
            '\t\t\t\t\t\t<image this="{inm}" uniqueguid="{inm}" componentimage="{cn}" width="944" height="126" colour="#FFFFFFFF" dockpoint="Center" canresizeheight="true" canresizewidth="true" tile="false" margin="34.00,34.00,34.00,34.00"/>\n'
            '\t\t\t\t\t\t<image this="{ihv}" uniqueguid="{ihv}" componentimage="{ch}" width="944" height="126" colour="{hc}" dockpoint="Center" canresizeheight="true" canresizewidth="true" tile="false" margin="34.00,34.00,34.00,34.00"/>\n'
            '\t\t\t\t\t</imagemetrics>\n'
            '{trans}'
            '{text}\n'
            '\t\t\t\t</{name}>'
        ).format(
            name=name, st=st_id, dis=dis, inm=img_n, ihv=img_h,
            cn=ci_norm, ch=ci_hov, hc=hov_col, trans=trans_xml,
            text=component_text(12, tc, "Left", "body_12", "8.00,8.00"),
        )

    t_to_hover = (
        '\t\t\t\t\t<transitionmap>\n'
        '\t\t\t\t\t\t<transition transition_m_target_state="{tgt}" transition_m_transition_time="100" transition_m_interpolation_property_mask="64"/>\n'
        '\t\t\t\t\t</transitionmap>\n'
    ).format(tgt=st_hover)
    t_to_active = (
        '\t\t\t\t\t<transitionmap>\n'
        '\t\t\t\t\t\t<transition index="1" transition_m_target_state="{tgt}" transition_m_transition_time="150" transition_m_interpolation_property_mask="64"/>\n'
        '\t\t\t\t\t</transitionmap>\n'
    ).format(tgt=st_active)

    parts = [
        make_state("active", st_active, "#FFFFFF00", "#E8DEC8FF", False, t_to_hover),
        make_state("hover", st_hover, "#FFFFFFFF", "#F4EBD6FF", False, t_to_active),
        make_state("down", st_down, "#FFFFFFFF", "#E8DEC8FF", False),
        make_state("down_off", st_down_off, "#FFFFFF00", "#E8DEC8FF", False),
        make_state("inactive", st_inactive, "#FFFFFF00", "#817969FF", True),
        make_state("selected", st_selected, "#FFFFFFFF", "#F4EBD6FF", False),
        make_state("selected_hover", st_sel_hover, "#FFFFFFFF", "#FFF4DCFF", False),
        make_state("selected_down", st_sel_down, "#FFFFFFFF", "#F4EBD6FF", False),
        make_state("selected_down_off", st_sel_down_off, "#FFFFFFFF", "#F4EBD6FF", False),
    ]
    comp_xml = (
        '\t\t<legion_mg_subrow this="{comp}" id="legion_mg_subrow" priority="122" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{comp}" currentstate="{first}" defaultstate="{first}">\n'
        '\t\t\t<callbackwithcontextlist>\n'
        '\t\t\t\t<callback_with_context callback_id="Button"/>\n'
        '\t\t\t</callbackwithcontextlist>\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{cn}" uniqueguid="{cn}" imagepath="ui/skins/default/legion_manager_subrow.png"/>\n'
        '\t\t\t\t<component_image this="{ch}" uniqueguid="{ch}" imagepath="ui/skins/default/legion_manager_subrow_hover.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '{states}\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_subrow>'
    ).format(comp=comp, first=st_active, cn=ci_norm, ch=ci_hov, states="\n".join(parts))
    write("subrow.twui.xml", wrap_layout(root, "legion_mg_subrow", comp, comp_xml, root_xml))


def gen_smoke_top():
    """复刻 WH3 原生顶部流动烟雾动画（ui/effects/materials/magic_flame.xml.material + effect_panel_smoke.dds）。"""
    root, _, root_xml = root_block()
    comp = uid()
    state = uid()
    ci = uid()
    img = uid()
    comp_xml = (
        '\t\t<legion_mg_smoke_top this="{comp}" id="legion_mg_smoke_top" priority="121" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{comp}" currentstate="{st}" defaultstate="{st}">\n'
        '\t\t\t<callbackwithcontextlist>\n'
        '\t\t\t\t<callback_with_context callback_id="ContextVisibilitySetter" context_object_id="CcoStaticObject" context_function_id="IsLoadingScreenActive == false"/>\n'
        '\t\t\t</callbackwithcontextlist>\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{ci}" uniqueguid="{ci}"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<default this="{st}" name="default" width="996" height="180" interactive="false" material_name="ui/effects/materials/magic_flame.xml.material" uniqueguid="{st}">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="{img}" uniqueguid="{img}" componentimage="{ci}" width="996" height="180" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '\t\t\t\t\t<material_m_parameter_overrides>\n'
        '\t\t\t\t\t\t<property name="distortion_strength" x="0.200000003" y="0" z="0" w="0" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property name="flow_speed" x="-0.00999999978" y="0" z="0" w="0" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_distortion" x="0.100000001" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_ro" x="0" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_speed1" x="0.150000006" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_speed2" x="0.100000001" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_strength" x="0" y="0" z="0" w="0" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_tiling" x="2" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="uv_distortion_pan" x="0.100000001" y="0.100000001" z="0" w="0" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property name="u_tiling" x="8" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="v_tiling" x="5" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="heat_percent" x="1" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t</material_m_parameter_overrides>\n'
        '\t\t\t\t\t<material_m_texture_overrides>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_effect_colours" filepath="ui\\effects\\textures\\effect_panel_smoke.dds" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_heat_mask" filepath="ui\\effects\\textures\\panel_smoke_heat_DU.dds" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_shape_flow" filepath="ui\\effects\\textures\\magic_flame_flow_UD.dds" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_uv_distortion" filepath="commontextures\\cloud_shadow_02.dds" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_uv_element" filepath="commontextures\\default_noise1.dds" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_general_mask" filepath="commontextures\\default_white.dds" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_sparkle1" filepath="commontextures\\volumetric_noise.dds" is_override_of_default="false"/>\n'
        '\t\t\t\t\t</material_m_texture_overrides>\n'
        '\t\t\t\t</default>\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_smoke_top>'
    ).format(comp=comp, st=state, ci=ci, img=img)
    write("smoke_top.twui.xml", wrap_layout(root, "legion_mg_smoke_top", comp, comp_xml, root_xml))


def gen_smoke_bottom():
    """复刻 WH3 原生底部流动烟雾动画（与顶部镜像翻转，贴底向上柔和晕染）。"""
    root, _, root_xml = root_block()
    comp = uid()
    state = uid()
    ci = uid()
    img = uid()
    comp_xml = (
        '\t\t<legion_mg_smoke_bottom this="{comp}" id="legion_mg_smoke_bottom" priority="121" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{comp}" currentstate="{st}" defaultstate="{st}">\n'
        '\t\t\t<callbackwithcontextlist>\n'
        '\t\t\t\t<callback_with_context callback_id="ContextVisibilitySetter" context_object_id="CcoStaticObject" context_function_id="IsLoadingScreenActive == false"/>\n'
        '\t\t\t</callbackwithcontextlist>\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{ci}" uniqueguid="{ci}"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<default this="{st}" name="default" width="996" height="180" interactive="false" material_name="ui/effects/materials/magic_flame.xml.material" uniqueguid="{st}">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="{img}" uniqueguid="{img}" componentimage="{ci}" width="996" height="180" y_flipped="true" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '\t\t\t\t\t<material_m_parameter_overrides>\n'
        '\t\t\t\t\t\t<property name="distortion_strength" x="0.200000003" y="0" z="0" w="0" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property name="flow_speed" x="-0.00999999978" y="0" z="0" w="0" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_distortion" x="0.100000001" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_ro" x="0" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_speed1" x="0.150000006" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_speed2" x="0.100000001" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_strength" x="0" y="0" z="0" w="0" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property name="sparkle_tiling" x="2" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="uv_distortion_pan" x="0.100000001" y="0.100000001" z="0" w="0" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property name="u_tiling" x="8" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="v_tiling" x="5" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property name="heat_percent" x="1" y="0" z="0" w="0" is_override_of_default="false"/>\n'
        '\t\t\t\t\t</material_m_parameter_overrides>\n'
        '\t\t\t\t\t<material_m_texture_overrides>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_effect_colours" filepath="ui\\effects\\textures\\effect_panel_smoke.dds" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_heat_mask" filepath="ui\\effects\\textures\\panel_smoke_heat_DU.dds" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_shape_flow" filepath="ui\\effects\\textures\\magic_flame_flow_UD.dds" is_override_of_default="true"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_uv_distortion" filepath="commontextures\\cloud_shadow_02.dds" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_uv_element" filepath="commontextures\\default_noise1.dds" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_general_mask" filepath="commontextures\\default_white.dds" is_override_of_default="false"/>\n'
        '\t\t\t\t\t\t<property slot_id="t_xml_sparkle1" filepath="commontextures\\volumetric_noise.dds" is_override_of_default="false"/>\n'
        '\t\t\t\t\t</material_m_texture_overrides>\n'
        '\t\t\t\t</default>\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_smoke_bottom>'
    ).format(comp=comp, st=state, ci=ci, img=img)
    write("smoke_bottom.twui.xml", wrap_layout(root, "legion_mg_smoke_bottom", comp, comp_xml, root_xml))


def gen_scroll_list():
    """WH3 原生 Listview 滚动容器（list_clip + list_box + vslider/handle/top/bottom）。"""
    root, _, root_xml = root_block()
    lv = uid()
    lv_st = uid()
    clip = uid()
    clip_st = uid()
    box = uid()
    box_st = uid()
    vs = uid()
    vs_st_act = uid()
    vs_st_inact = uid()
    vs_ci = uid()
    vs_img_act = uid()
    vs_img_inact = uid()
    hdl = uid()
    hdl_st_act = uid()
    hdl_st_hov = uid()
    hdl_st_down = uid()
    hdl_st_inact = uid()
    hdl_ci_main = uid()
    hdl_ci_under = uid()
    top_btn = uid()
    bot_btn = uid()

    def make_slider_arrow(comp_id, comp_uid, cb_id, dock, offset, img_act, img_press, img_hov):
        ci_a = uid()
        ci_p = uid()
        ci_h = uid()
        states_def = [
            ("active", ci_a, False),
            ("hover", ci_h, False),
            ("down", ci_p, False),
            ("down_off", ci_a, False),
            ("inactive", ci_a, True),
        ]
        first_st = uid()
        s_parts = []
        for idx, (sname, ci_use, dis) in enumerate(states_def):
            st = first_st if idx == 0 else uid()
            im = uid()
            dis_attr = ' disabled="true"' if dis else ""
            s_parts.append(
                '\t\t\t\t<{sn} this="{st}" name="{sn}" uniqueguid="{st}" width="10" height="14" interactive="true"{dis}>\n'
                '\t\t\t\t\t<imagemetrics>\n'
                '\t\t\t\t\t\t<image this="{im}" uniqueguid="{im}" componentimage="{ci}" width="10" height="14" dockpoint="Center"/>\n'
                '\t\t\t\t\t</imagemetrics>\n'
                '\t\t\t\t</{sn}>'.format(sn=sname, st=st, dis=dis_attr, im=im, ci=ci_use)
            )
        return (
            '\t\t<{cid} this="{u}" id="{cid}" docking="{dock}" dock_offset="{off}" component_anchor_point="0.50,0.50" priority="124" tooltipslocalised="true"\n'
            '\t\t\tuniqueguid="{u}" currentstate="{fst}" defaultstate="{fst}">\n'
            '\t\t\t<callbackwithcontextlist>\n'
            '\t\t\t\t<callback_with_context callback_id="{cb}"/>\n'
            '\t\t\t</callbackwithcontextlist>\n'
            '\t\t\t<userproperties>\n'
            '\t\t\t\t<property name="stepSize" value="132"/>\n'
            '\t\t\t</userproperties>\n'
            '\t\t\t<componentimages>\n'
            '\t\t\t\t<component_image this="{cia}" uniqueguid="{cia}" imagepath="{ia}"/>\n'
            '\t\t\t\t<component_image this="{cip}" uniqueguid="{cip}" imagepath="{ip}"/>\n'
            '\t\t\t\t<component_image this="{cih}" uniqueguid="{cih}" imagepath="{ih}"/>\n'
            '\t\t\t</componentimages>\n'
            '\t\t\t<states>\n'
            '{states}\n'
            '\t\t\t</states>\n'
            '\t\t</{cid}>'
        ).format(
            cid=comp_id, u=comp_uid, dock=dock, off=offset, fst=first_st, cb=cb_id,
            cia=ci_a, cip=ci_p, cih=ci_h, ia=img_act, ip=img_press, ih=img_hov,
            states="\n".join(s_parts),
        )

    def make_handle_state(sname, st_uid, ci_use, col_main, dis=False):
        im_m = uid()
        dis_attr = ' disabled="true"' if dis else ""
        return (
            '\t\t\t\t<{sn} this="{st}" name="{sn}" uniqueguid="{st}" width="8" height="44" interactive="true"{dis}>\n'
            '\t\t\t\t\t<imagemetrics>\n'
            '\t\t\t\t\t\t<image this="{imm}" uniqueguid="{imm}" componentimage="{cim}" width="8" height="44" colour="{col}" dockpoint="Center" canresizeheight="true" canresizewidth="false" tile="false" margin="6.00,2.00,6.00,2.00"/>\n'
            '\t\t\t\t\t</imagemetrics>\n'
            '\t\t\t\t</{sn}>'
        ).format(sn=sname, st=st_uid, dis=dis_attr, imm=im_m, cim=ci_use, col=col_main)

    top_xml = make_slider_arrow(
        "top", top_btn, "SliderDecrementButton", "Top Center", "0.00,-8.00",
        "ui/skins/default/slider_vertical_top_active.png",
        "ui/skins/default/slider_vertical_top_pressed.png",
        "ui/skins/default/slider_vertical_top_hover.png",
    )
    bot_xml = make_slider_arrow(
        "bottom", bot_btn, "SliderIncrementButton", "Bottom Center", "0.00,8.00",
        "ui/skins/default/slider_vertical_bottom_active.png",
        "ui/skins/default/slider_vertical_bottom_pressed.png",
        "ui/skins/default/slider_vertical_bottom_hover.png",
    )

    content = (
        '<?xml version="1.0"?>\n'
        '<layout version="142" comment="" precache_condition="">\n'
        '\t<hierarchy>\n'
        '\t\t<root this="{root}">\n'
        '\t\t\t<legion_mg_scroll_list this="{lv}">\n'
        '\t\t\t\t<list_clip this="{clip}">\n'
        '\t\t\t\t\t<list_box this="{box}"/>\n'
        '\t\t\t\t</list_clip>\n'
        '\t\t\t\t<vslider this="{vs}">\n'
        '\t\t\t\t\t<handle this="{hdl}"/>\n'
        '\t\t\t\t\t<top this="{top}"/>\n'
        '\t\t\t\t\t<bottom this="{bot}"/>\n'
        '\t\t\t\t</vslider>\n'
        '\t\t\t</legion_mg_scroll_list>\n'
        '\t\t</root>\n'
        '\t</hierarchy>\n'
        '\t<components>\n'
        '\t\t<legion_mg_scroll_list this="{lv}" id="legion_mg_scroll_list" priority="121" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{lv}" currentstate="{lv_st}" defaultstate="{lv_st}">\n'
        '\t\t\t<callbackwithcontextlist>\n'
        '\t\t\t\t<callback_with_context callback_id="Listview">\n'
        '\t\t\t\t\t<child_m_user_properties>\n'
        '\t\t\t\t\t\t<property name="dont_reset" value=""/>\n'
        '\t\t\t\t\t</child_m_user_properties>\n'
        '\t\t\t\t</callback_with_context>\n'
        '\t\t\t</callbackwithcontextlist>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<newstate this="{lv_st}" name="NewState" uniqueguid="{lv_st}" width="984" height="600" interactive="true"/>\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_scroll_list>\n'
        '\t\t<list_clip this="{clip}" id="list_clip" clipchildren="true" docking="Top Left" priority="121" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{clip}" currentstate="{clip_st}" defaultstate="{clip_st}">\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<newstate this="{clip_st}" name="NewState" uniqueguid="{clip_st}" width="960" height="600" interactive="true"/>\n'
        '\t\t\t</states>\n'
        '\t\t</list_clip>\n'
        '\t\t<list_box this="{box}" id="list_box" docking="Top Left" priority="121" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{box}" currentstate="{box_st}" defaultstate="{box_st}">\n'
        '\t\t\t<callbackwithcontextlist>\n'
        '\t\t\t\t<callback_with_context callback_id="List"/>\n'
        '\t\t\t\t<callback_with_context callback_id="LayoutFinishedReporterCallback"/>\n'
        '\t\t\t</callbackwithcontextlist>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<newstate this="{box_st}" name="NewState" uniqueguid="{box_st}" width="960" height="600" interactive="true"/>\n'
        '\t\t\t</states>\n'
        '\t\t\t<LayoutEngine type="List" spacing="0.00,0.00" sizetocontent="true">\n'
        '\t\t\t\t<columnwidths>\n'
        '\t\t\t\t\t<column width="960"/>\n'
        '\t\t\t\t</columnwidths>\n'
        '\t\t\t</LayoutEngine>\n'
        '\t\t</list_box>\n'
        '\t\t<vslider this="{vs}" id="vslider" docking="Center Right" dock_offset="0.00,0.00" component_anchor_point="1.00,0.50" priority="123" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{vs}" currentstate="{vs_act}" defaultstate="{vs_act}">\n'
        '\t\t\t<callbackwithcontextlist>\n'
        '\t\t\t\t<callback_with_context callback_id="VSlider"/>\n'
        '\t\t\t</callbackwithcontextlist>\n'
        '\t\t\t<userproperties>\n'
        '\t\t\t\t<property name="Notify" value=""/>\n'
        '\t\t\t\t<property name="Value" value="0"/>\n'
        '\t\t\t\t<property name="maxValue" value="100"/>\n'
        '\t\t\t\t<property name="minValue" value="0"/>\n'
        '\t\t\t\t<property name="stepSize" value="132"/>\n'
        '\t\t\t</userproperties>\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{vs_ci}" uniqueguid="{vs_ci}" imagepath="ui/skins/default/legion_manager_scroll_track.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<active this="{vs_act}" name="active" uniqueguid="{vs_act}" width="10" height="556" interactive="true">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="{vs_ia}" uniqueguid="{vs_ia}" componentimage="{vs_ci}" width="10" height="556" colour="#FFFFFFFF" dockpoint="Center" canresizeheight="true" canresizewidth="false" tile="false" margin="6.00,2.00,6.00,2.00"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '\t\t\t\t</active>\n'
        '\t\t\t\t<inactive this="{vs_in}" name="inactive" uniqueguid="{vs_in}" width="10" height="556" interactive="false" disabled="true">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="{vs_ii}" uniqueguid="{vs_ii}" componentimage="{vs_ci}" width="10" height="556" colour="#FFFFFF44" dockpoint="Center" canresizeheight="true" canresizewidth="false" tile="false" margin="6.00,2.00,6.00,2.00"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '\t\t\t\t</inactive>\n'
        '\t\t\t</states>\n'
        '\t\t</vslider>\n'
        '\t\t<handle this="{hdl}" id="handle" priority="124" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{hdl}" currentstate="{h_act}" defaultstate="{h_act}">\n'
        '\t\t\t<callbackwithcontextlist>\n'
        '\t\t\t\t<callback_with_context callback_id="VSliderHandle"/>\n'
        '\t\t\t</callbackwithcontextlist>\n'
        '\t\t\t<userproperties>\n'
        '\t\t\t\t<property name="min_size" value="32"/>\n'
        '\t\t\t</userproperties>\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{h_cm}" uniqueguid="{h_cm}" imagepath="ui/skins/default/legion_manager_scroll_thumb.png"/>\n'
        '\t\t\t\t<component_image this="{h_cu}" uniqueguid="{h_cu}" imagepath="ui/skins/default/legion_manager_scroll_thumb_hover.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '{hdl_states}\n'
        '\t\t\t</states>\n'
        '\t\t</handle>\n'
        '{top_xml}\n'
        '{bot_xml}\n'
        '{root_xml}\n'
        '\t</components>\n'
        '</layout>\n'
    ).format(
        root=root, lv=lv, lv_st=lv_st, clip=clip, clip_st=clip_st, box=box, box_st=box_st,
        vs=vs, vs_act=vs_st_act, vs_in=vs_st_inact, vs_ci=vs_ci, vs_ia=vs_img_act, vs_ii=vs_img_inact,
        hdl=hdl, h_act=hdl_st_act, h_cm=hdl_ci_main, h_cu=hdl_ci_under,
        hdl_states="\n".join([
            make_handle_state("active", hdl_st_act, hdl_ci_main, "#FFFFFFFF"),
            make_handle_state("hover", hdl_st_hov, hdl_ci_under, "#FFFFFFFF"),
            make_handle_state("down_off", hdl_st_down, hdl_ci_main, "#E0D0B0FF"),
            make_handle_state("inactive", hdl_st_inact, hdl_ci_main, "#FFFFFF55", dis=True),
        ]),
        top=top_btn, bot=bot_btn, top_xml=top_xml, bot_xml=bot_xml, root_xml=root_xml,
    )
    write("scroll_list.twui.xml", content)


def gen_row_host():
    """透明轻量行容器（挂载为 list_box 直接子项，锁定缩放防止 LayoutEngine 拉伸子控件）。"""
    root, _, root_xml = root_block()
    comp = uid()
    st = uid()
    comp_xml = (
        '\t\t<legion_mg_row_host this="{c}" id="legion_mg_row_host" allowhorizontalresize="false" allowverticalresize="false" priority="121" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{c}" currentstate="{s}" defaultstate="{s}">\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<newstate this="{s}" name="NewState" uniqueguid="{s}" width="960" height="132" interactive="false"/>\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_row_host>'
    ).format(c=comp, s=st)
    write("row_host.twui.xml", wrap_layout(root, "legion_mg_row_host", comp, comp_xml, root_xml))


def gen_button():
    """通用暗金按钮（菜单项、弹窗按钮、分页按钮、停止按钮）。"""
    gen_stateful(
        "button.twui.xml", "legion_mg_button", 160, 30,
        [
            ("active", "#4A3D28FF", "#1E1913FF", "#E8DEC8FF", False),
            ("hover", "#A88749FF", "#2E261BFF", "#FFF4DCFF", False),
            ("down", "#7C653EFF", "#241E15FF", "#E8DEC8FF", False),
            ("down_off", "#4A3D28FF", "#1E1913FF", "#E8DEC8FF", False),
            ("inactive", "#2E271CFF", "#15120EFF", "#6E6350FF", True),
            ("selected", "#C89F52FF", "#342A1CFF", "#FFE2A3FF", False),
            ("selected_hover", "#D8B36AFF", "#3F3322FF", "#FFF0CAFF", False),
            ("selected_down", "#C89F52FF", "#342A1CFF", "#FFE2A3FF", False),
            ("selected_down_off", "#C89F52FF", "#342A1CFF", "#FFE2A3FF", False),
        ],
        align="Center", offset="4.00,4.00",
    )


def gen_icon_button():
    """行内幽灵图标按钮：默认透明无框，悬停浮现柔和暗金微框。"""
    gen_stateful(
        "icon_button.twui.xml", "legion_mg_icon_button", 28, 28,
        [
            ("active", None, None, "#C9B182FF", False),
            ("hover", "#786138B8", "#322819C8", "#F4E6C5FF", False),
            ("down", "#78613888", "#241D13C8", "#E8DEC8FF", False),
            ("down_off", None, None, "#C9B182FF", False),
            ("inactive", None, None, "#6E6350FF", True),
            ("selected", "#8C7142B8", "#342919C8", "#FFE2A3FF", False),
            ("selected_hover", "#B39256D0", "#3F321FD8", "#FFF0CAFF", False),
            ("selected_down", "#8C7142B8", "#342919C8", "#FFE2A3FF", False),
            ("selected_down_off", "#8C7142B8", "#342919C8", "#FFE2A3FF", False),
        ],
        align="Center", offset="2.00,2.00",
    )


def gen_header_icon_btn():
    """顶栏暗金微框方形图标按钮（新建、刷新）。"""
    gen_stateful(
        "header_icon_btn.twui.xml", "legion_mg_header_icon_btn", 30, 30,
        [
            ("active", "#4B3E2AFF", "#1E1A14FF", "#C9B182FF", False),
            ("hover", "#B39256FF", "#342A1CFF", "#F4E6C5FF", False),
            ("down", "#7A633BFF", "#241D14FF", "#E8DEC8FF", False),
            ("down_off", "#4B3E2AFF", "#1E1A14FF", "#C9B182FF", False),
            ("inactive", "#2E271CFF", "#15120EFF", "#6E6350FF", True),
            ("selected", "#B39256FF", "#342A1CFF", "#FFE2A3FF", False),
            ("selected_hover", "#CFA862FF", "#3E3220FF", "#FFF0CAFF", False),
            ("selected_down", "#B39256FF", "#342A1CFF", "#FFE2A3FF", False),
            ("selected_down_off", "#B39256FF", "#342A1CFF", "#FFE2A3FF", False),
        ],
        align="Center", offset="2.00,2.00",
    )


def gen_close_icon_btn():
    """顶栏关闭按钮：常态同暗金微框，悬停暗红警示。"""
    gen_stateful(
        "close_icon_btn.twui.xml", "legion_mg_close_icon_btn", 30, 30,
        [
            ("active", "#4B3E2AFF", "#1E1A14FF", "#C9B182FF", False),
            ("hover", "#B8544BFF", "#4A1F1CFF", "#F8C4BEFF", False),
            ("down", "#8F3D36FF", "#351614FF", "#F8C4BEFF", False),
            ("down_off", "#4B3E2AFF", "#1E1A14FF", "#C9B182FF", False),
            ("inactive", "#2E271CFF", "#15120EFF", "#6E6350FF", True),
            ("selected", "#B8544BFF", "#4A1F1CFF", "#F8C4BEFF", False),
            ("selected_hover", "#CE6258FF", "#582420FF", "#FFDAD6FF", False),
            ("selected_down", "#B8544BFF", "#4A1F1CFF", "#F8C4BEFF", False),
            ("selected_down_off", "#B8544BFF", "#4A1F1CFF", "#F8C4BEFF", False),
        ],
        align="Center", offset="2.00,2.00", font_size=14, fontcat="body_14",
    )


# ---------------- 输入框 ----------------

def gen_input():
    root = uid()
    root_state = uid()
    comp = uid()
    active_state = uid()
    ci = uid()
    img_outer = uid()
    img_inner = uid()
    hl_comp = uid()
    hl_state = uid()
    hl_ci = uid()
    hl_img = uid()
    content = (
        '<?xml version="1.0"?>\n'
        '<layout version="142" comment="" precache_condition="">\n'
        '\t<hierarchy>\n'
        '\t\t<root this="{root}">\n'
        '\t\t\t<legion_mg_input this="{comp}">\n'
        '\t\t\t\t<highlight this="{hl_comp}"/>\n'
        '\t\t\t</legion_mg_input>\n'
        '\t\t</root>\n'
        '\t</hierarchy>\n'
        '\t<components>\n'
        '\t\t<root this="{root}" id="root" tooltipslocalised="true" uniqueguid="{root}" currentstate="{root_state}" defaultstate="{root_state}">\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<default this="{root_state}" name="default" width="1600" height="900" uniqueguid="{root_state}"/>\n'
        '\t\t\t</states>\n'
        '\t\t</root>\n'
        '\t\t<legion_mg_input this="{comp}" id="legion_mg_input" priority="155" tooltipslocalised="true" uniqueguid="{comp}" currentstate="{active_state}" defaultstate="{active_state}">\n'
        '\t\t\t<callbackwithcontextlist>\n'
        '\t\t\t\t<callback_with_context callback_id="TextInput"/>\n'
        '\t\t\t</callbackwithcontextlist>\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{ci}" uniqueguid="{ci}" imagepath="ui/skins/default/1x1_blank_white.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<active this="{active_state}" name="active" width="380" height="32" interactive="true" uniqueguid="{active_state}">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="{img_outer}" uniqueguid="{img_outer}" componentimage="{ci}" width="380" height="32" colour="#7C653EFF" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t\t<image this="{img_inner}" uniqueguid="{img_inner}" componentimage="{ci}" width="378" height="30" colour="#0F0D0AFF" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '\t\t\t\t\t<component_text text="" textvalign="Center" texthalign="Left" textxoffset="8.00,8.00" texthbehaviour="Never split" font_m_size="12" font_m_colour="#F4EBD6FF" font_m_leading="3" fontcat_name="body_12"/>\n'
        '\t\t\t\t</active>\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_input>\n'
        '\t\t<highlight this="{hl_comp}" id="highlight" docking="Center" component_anchor_point="0.50,0.50" priority="156" tooltipslocalised="true" uniqueguid="{hl_comp}" currentstate="{hl_state}" defaultstate="{hl_state}">\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{hl_ci}" uniqueguid="{hl_ci}" imagepath="ui/skins/default/1x1_blank_white.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<default this="{hl_state}" name="default" width="10" height="20" uniqueguid="{hl_state}">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="{hl_img}" uniqueguid="{hl_img}" componentimage="{hl_ci}" width="10" height="20" colour="#F4EBD655" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '\t\t\t\t</default>\n'
        '\t\t\t</states>\n'
        '\t\t</highlight>\n'
        '\t</components>\n'
        '</layout>\n'
    ).format(
        root=root, root_state=root_state, comp=comp, active_state=active_state,
        ci=ci, img_outer=img_outer, img_inner=img_inner,
        hl_comp=hl_comp, hl_state=hl_state, hl_ci=hl_ci, hl_img=hl_img,
    )
    write("input.twui.xml", content)


# ---------------- 纯文本标签 ----------------

def gen_text_only(filename, elem_id, width, height, size, colour, fontcat, offset, align="Left"):
    root, _, root_xml = root_block()
    comp = uid()
    state = uid()
    comp_xml = (
        '\t\t<{elem} this="{comp}" id="{elem}" priority="120" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{comp}" currentstate="{state}" defaultstate="{state}">\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<newstate this="{state}" name="NewState" uniqueguid="{state}" width="{w}" height="{h}" interactive="false">\n'
        '{text}\n'
        '\t\t\t\t</newstate>\n'
        '\t\t\t</states>\n'
        '\t\t</{elem}>'
    ).format(
        elem=elem_id, comp=comp, state=state, w=width, h=height,
        text=component_text(size, colour, align, fontcat, offset),
    )
    write(filename, wrap_layout(root, elem_id, comp, comp_xml, root_xml))


def gen_unit_card():
    """兵牌槽位模板（26×54）：active 普通态 / queued 正在招募态（压暗半透明）。"""
    root, _, root_xml = root_block()
    comp = uid()
    st_active = uid()
    st_queued = uid()
    ci_icon = uid()
    img_a = uid()
    img_q_icon = uid()
    comp_xml = (
        '\t\t<legion_mg_unit_card this="{comp}" id="legion_mg_unit_card" priority="123" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{comp}" currentstate="{sa}" defaultstate="{sa}">\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{ci0}" uniqueguid="{ci0}" imagepath="ui/skins/default/1x1_blank_white.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<active this="{sa}" name="active" uniqueguid="{sa}" width="26" height="54" interactive="false">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="{ia}" uniqueguid="{ia}" componentimage="{ci0}" width="26" height="54" colour="#FFFFFFFF" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '\t\t\t\t</active>\n'
        '\t\t\t\t<queued this="{sq}" name="queued" uniqueguid="{sq}" width="26" height="54" interactive="false">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="{iqi}" uniqueguid="{iqi}" componentimage="{ci0}" width="26" height="54" colour="#A0A0A085" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '\t\t\t\t</queued>\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_unit_card>'
    ).format(
        comp=comp, sa=st_active, sq=st_queued, ci0=ci_icon,
        ia=img_a, iqi=img_q_icon,
    )
    write("unit_card.twui.xml", wrap_layout(root, "legion_mg_unit_card", comp, comp_xml, root_xml))


def gen_unit_card_turns():
    """兵牌招募回合角标（26×18）：复用原版 icon_hourglass.png + 暗绿/暗棕金框横条 + 描边回合数字。"""
    root, _, root_xml = root_block()
    comp = uid()
    ci_white = uid()
    ci_hg = uid()
    first_state = uid()
    state_defs = [
        ("queued", "#8C6738FF", "#143612EE"),
        ("not_queued", "#8C6738FF", "#36210AEE"),
    ]
    parts = []
    for idx, (name, border_col, fill_col) in enumerate(state_defs):
        st = first_state if idx == 0 else uid()
        img_border = uid()
        img_fill = uid()
        img_hg = uid()
        parts.append(
            '\t\t\t\t<{name} this="{st}" name="{name}" uniqueguid="{st}" width="26" height="18" interactive="false">\n'
            '\t\t\t\t\t<imagemetrics>\n'
            '\t\t\t\t\t\t<image this="{ib}" uniqueguid="{ib}" componentimage="{cw}" offset="4.00,2.00" width="22" height="14" colour="{bc}" dockpoint="Top Left" canresizeheight="false" canresizewidth="false"/>\n'
            '\t\t\t\t\t\t<image this="{ifl}" uniqueguid="{ifl}" componentimage="{cw}" offset="5.00,3.00" width="20" height="12" colour="{fc}" dockpoint="Top Left" canresizeheight="false" canresizewidth="false"/>\n'
            '\t\t\t\t\t\t<image this="{ihg}" uniqueguid="{ihg}" componentimage="{chg}" offset="0.00,1.00" width="11" height="16" colour="#FFFFFFFF" dockpoint="Top Left" canresizeheight="false" canresizewidth="false"/>\n'
            '\t\t\t\t\t</imagemetrics>\n'
            '\t\t\t\t\t<component_text\n'
            '\t\t\t\t\t\ttext=""\n'
            '\t\t\t\t\t\ttextvalign="Center"\n'
            '\t\t\t\t\t\ttexthalign="Center"\n'
            '\t\t\t\t\t\ttextxoffset="9.00,1.00"\n'
            '\t\t\t\t\t\ttexthbehaviour="Never split"\n'
            '\t\t\t\t\t\tfont_m_size="10"\n'
            '\t\t\t\t\t\tfont_m_colour="#FFF8D7FF"\n'
            '\t\t\t\t\t\tfont_m_leading="3"\n'
            '\t\t\t\t\t\tfontcat_name="body_10"\n'
            '\t\t\t\t\t\ttext_shader_name="text_outline_t0"\n'
            '\t\t\t\t\t\ttextshadervars="0.00,0.00,0.00,1.00"/>\n'
            '\t\t\t\t</{name}>'.format(
                name=name, st=st, ib=img_border, ifl=img_fill, ihg=img_hg,
                cw=ci_white, chg=ci_hg, bc=border_col, fc=fill_col,
            )
        )
    comp_xml = (
        '\t\t<legion_mg_unit_card_turns this="{comp}" id="legion_mg_unit_card_turns" priority="124" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{comp}" currentstate="{first}" defaultstate="{first}">\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{cw}" uniqueguid="{cw}" imagepath="ui/skins/default/1x1_blank_white.png"/>\n'
        '\t\t\t\t<component_image this="{chg}" uniqueguid="{chg}" imagepath="ui/skins/default/icon_hourglass.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '{states}\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_unit_card_turns>'
    ).format(comp=comp, first=first_state, cw=ci_white, chg=ci_hg, states="\n".join(parts))
    write("unit_card_turns.twui.xml", wrap_layout(root, "legion_mg_unit_card_turns", comp, comp_xml, root_xml))


def main():
    # 1. 容器背景
    gen_image_static("panel.twui.xml", "legion_mg_panel", 1000, 680,
                     "ui/skins/default/legion_manager_panel_bg.png",
                     interactive=True, margin="18.00,18.00,18.00,18.00")
    gen_image_static("header.twui.xml", "legion_mg_header", 998, 50,
                     "ui/skins/default/legion_manager_header_bg.png",
                     interactive=False,
                     text_spec=(16, "#EFE0BDFF", "Left", "body_14", "14.00,8.00"))
    gen_image_static("footer.twui.xml", "legion_mg_footer", 998, 42,
                     "ui/skins/default/legion_manager_footer_bg.png",
                     interactive=False)
    gen_image_static("subrow_commander.twui.xml", "legion_mg_subrow_commander", 944, 126,
                     "ui/skins/default/legion_manager_card_commander.png",
                     interactive=False, margin="8.00,12.00,8.00,12.00")
    gen_smoke_top()
    gen_smoke_bottom()
    gen_scroll_list()
    gen_row_host()

    # 2. 交互控件
    gen_row()
    gen_subrow()
    gen_button()
    gen_icon_button()
    gen_header_icon_btn()
    gen_close_icon_btn()
    gen_input()

    # 3. 进度条、头像框、胶囊
    gen_double_rect_static("bar_bg.twui.xml", "legion_mg_bar_bg", 144, 8, "#362D20FF", "#0F0D0AFF")
    gen_image_static("bar_fill_hp.twui.xml", "legion_mg_bar_fill_hp", 142, 6,
                     "ui/skins/default/legion_manager_bar_hp_fill.png")
    gen_image_static("bar_fill_ap.twui.xml", "legion_mg_bar_fill_ap", 142, 6,
                     "ui/skins/default/legion_manager_bar_ap_fill.png")
    gen_text_only("bar_label.twui.xml", "legion_mg_bar_label", 44, 18,
                  12, "#DDD0B6FF", "body_12", "0.00,0.00", align="Right")

    gen_double_rect_static("portrait_frame.twui.xml", "legion_mg_portrait_frame", 54, 62, "#544632FF", "#110E0AFF", clipchildren=True)
    gen_image_static("portrait_frame_gold.twui.xml", "legion_mg_portrait_frame_gold", 54, 62,
                     "ui/skins/default/legion_manager_portrait_gold_border.png")

    gen_image_static("pill_stance.twui.xml", "legion_mg_pill_stance", 56, 20,
                     "ui/skins/default/legion_manager_pill_stance.png",
                     margin="3.00,5.00,3.00,5.00",
                     text_spec=(11, "#D6B97EFF", "Center", "body_12", "4.00,4.00"))
    gen_image_static("pill_cmd.twui.xml", "legion_mg_pill_cmd", 96, 22,
                     "ui/skins/default/legion_manager_pill_cmd.png",
                     margin="4.00,10.00,4.00,10.00",
                     text_spec=(12, "#B8D49EFF", "Center", "body_12", "8.00,8.00"))
    gen_image_static("pill_leader.twui.xml", "legion_mg_pill_leader", 40, 18,
                     "ui/skins/default/legion_manager_pill_leader.png",
                     margin="3.00,5.00,3.00,5.00",
                     text_spec=(11, "#F2D388FF", "Center", "body_12", "3.00,3.00"))

    # 4. 分隔线、图标与文字标签
    gen_image_static("accent.twui.xml", "legion_mg_accent", 520, 2,
                     "ui/skins/default/legion_manager_hdivider.png")
    gen_image_static("vline.twui.xml", "legion_mg_vline", 2, 108,
                     "ui/skins/default/legion_manager_vdivider.png")
    gen_image_static("icon.twui.xml", "legion_mg_icon", 32, 32,
                     "ui/skins/default/1x1_blank_white.png")
    gen_unit_card()
    gen_unit_card_turns()

    gen_text_only("label.twui.xml", "legion_mg_label", 360, 24,
                  13, "#BFA77AFF", "body_12", "2.00,2.00")
    gen_text_only("badge_label.twui.xml", "legion_mg_badge_label", 320, 24,
                  14, "#F4EBD6FF", "body_14", "2.00,2.00")
    gen_text_only("value_label.twui.xml", "legion_mg_value_label", 320, 22,
                  12, "#C8B99DFF", "body_12", "2.00,2.00")
    gen_text_only("muted_label.twui.xml", "legion_mg_muted_label", 320, 20,
                  11, "#8E7D60FF", "body_12", "2.00,2.00")

    print("Generated 33 twui templates in", OUT_DIR)


if __name__ == "__main__":
    main()
