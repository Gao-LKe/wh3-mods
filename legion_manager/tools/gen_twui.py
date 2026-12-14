"""生成军团管理自定义 UI 模板（WH3 twui v142，全部独立 UUID）。

用法：
    uv run --no-project python tools/gen_twui.py
输出：
    src/ui/legion_manager/{panel,header,label,row,subrow,button,accent,input,
    icon,portrait_frame,badge_label,value_label}.twui.xml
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


def doc(root_this, comp_xml):
    return (
        '<?xml version="1.0"?>\n'
        '<layout version="142" comment="" precache_condition="">\n'
        '\t<hierarchy>\n'
        '\t\t<root this="%s">\n'
        '\t\t\t%s\n'
        '\t\t</root>\n'
        '\t</hierarchy>\n'
        '\t<components>\n'
        '%s\n'
        '%s\n'
        '\t</components>\n'
        '</layout>\n'
    )


def write(name, content):
    os.makedirs(OUT_DIR, exist_ok=True)
    with open(os.path.join(OUT_DIR, name), "w", encoding="utf-8", newline="\n") as f:
        f.write(content)


# ---------------- panel ----------------
def gen_panel():
    root, root_state, root_xml = root_block()
    comp = uid()
    state = uid()
    ci_blank = uid()
    ci_border = uid()
    img_bg = uid()
    img_border = uid()
    comp_xml = (
        '\t\t<legion_mg_panel this="%s" id="legion_mg_panel" priority="120" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="%s" currentstate="%s" defaultstate="%s">\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="%s" uniqueguid="%s" imagepath="ui/skins/default/1x1_blank_white.png"/>\n'
        '\t\t\t\t<component_image this="%s" uniqueguid="%s" imagepath="ui/skins/default/panel_back_border.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<active this="%s" name="active" uniqueguid="%s" width="860" height="560" interactive="true">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="%s" uniqueguid="%s" componentimage="%s" width="860" height="560" colour="#1C1D19FF"/>\n'
        '\t\t\t\t\t\t<image this="%s" uniqueguid="%s" componentimage="%s" width="860" height="560" tile="true" margin="30.00,30.00,30.00,30.00"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '%s\n'
        '\t\t\t\t</active>\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_panel>'
    ) % (
        comp, comp, state, state,
        ci_blank, ci_blank, ci_border, ci_border,
        state, state,
        img_bg, img_bg, ci_blank,
        img_border, img_border, ci_border,
        component_text(12, "#E8DABFFF", "Center"),
    )
    content = (
        '<?xml version="1.0"?>\n'
        '<layout version="142" comment="" precache_condition="">\n'
        '\t<hierarchy>\n'
        '\t\t<root this="%s">\n'
        '\t\t\t<legion_mg_panel this="%s"/>\n'
        '\t\t</root>\n'
        '\t</hierarchy>\n'
        '\t<components>\n'
        '%s\n'
        '%s\n'
        '\t</components>\n'
        '</layout>\n'
    ) % (root, comp, comp_xml, root_xml)
    write("panel.twui.xml", content)


# ---------------- header / label / accent ----------------
def gen_header():
    root, root_state, root_xml = root_block()
    comp = uid()
    state = uid()
    ci = uid()
    img = uid()
    comp_xml = (
        '\t\t<legion_mg_header this="%s" id="legion_mg_header" priority="120" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="%s" currentstate="%s" defaultstate="%s">\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="%s" uniqueguid="%s" imagepath="ui/skins/default/1x1_blank_white.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<active this="%s" name="active" uniqueguid="%s" width="520" height="34" interactive="false">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="%s" uniqueguid="%s" componentimage="%s" width="520" height="34" colour="#353027FF" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '%s\n'
        '\t\t\t\t</active>\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_header>'
    ) % (
        comp, comp, state, state,
        ci, ci,
        state, state,
        img, img, ci,
        component_text(14, "#F4D9A3FF", "Left", "body_14", "12.00,8.00"),
    )
    content = (
        '<?xml version="1.0"?>\n'
        '<layout version="142" comment="" precache_condition="">\n'
        '\t<hierarchy>\n'
        '\t\t<root this="%s">\n'
        '\t\t\t<legion_mg_header this="%s"/>\n'
        '\t\t</root>\n'
        '\t</hierarchy>\n'
        '\t<components>\n'
        '%s\n'
        '%s\n'
        '\t</components>\n'
        '</layout>\n'
    ) % (root, comp, comp_xml, root_xml)
    write("header.twui.xml", content)


def gen_label():
    root, root_state, root_xml = root_block()
    comp = uid()
    state = uid()
    comp_xml = (
        '\t\t<legion_mg_label this="%s" id="legion_mg_label" priority="120" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="%s" currentstate="%s" defaultstate="%s">\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<newstate this="%s" name="NewState" uniqueguid="%s" width="360" height="26" interactive="false">\n'
        '%s\n'
        '\t\t\t\t</newstate>\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_label>'
    ) % (
        comp, comp, state, state,
        state, state,
        component_text(12, "#D8CCB2FF", "Left", "body_12", "4.00,4.00"),
    )
    content = (
        '<?xml version="1.0"?>\n'
        '<layout version="142" comment="" precache_condition="">\n'
        '\t<hierarchy>\n'
        '\t\t<root this="%s">\n'
        '\t\t\t<legion_mg_label this="%s"/>\n'
        '\t\t</root>\n'
        '\t</hierarchy>\n'
        '\t<components>\n'
        '%s\n'
        '%s\n'
        '\t</components>\n'
        '</layout>\n'
    ) % (root, comp, comp_xml, root_xml)
    write("label.twui.xml", content)


def gen_accent():
    root, root_state, root_xml = root_block()
    comp = uid()
    state = uid()
    ci = uid()
    img = uid()
    comp_xml = (
        '\t\t<legion_mg_accent this="%s" id="legion_mg_accent" priority="120" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="%s" currentstate="%s" defaultstate="%s">\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="%s" uniqueguid="%s" imagepath="ui/skins/default/1x1_blank_white.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<active this="%s" name="active" uniqueguid="%s" width="520" height="2" interactive="false">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="%s" uniqueguid="%s" componentimage="%s" width="520" height="2" colour="#9E7E43FF" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '\t\t\t\t</active>\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_accent>'
    ) % (
        comp, comp, state, state,
        ci, ci,
        state, state,
        img, img, ci,
    )
    content = (
        '<?xml version="1.0"?>\n'
        '<layout version="142" comment="" precache_condition="">\n'
        '\t<hierarchy>\n'
        '\t\t<root this="%s">\n'
        '\t\t\t<legion_mg_accent this="%s"/>\n'
        '\t\t</root>\n'
        '\t</hierarchy>\n'
        '\t<components>\n'
        '%s\n'
        '%s\n'
        '\t</components>\n'
        '</layout>\n'
    ) % (root, comp, comp_xml, root_xml)
    write("accent.twui.xml", content)


# ---------------- 有状态彩色控件（row / subrow / button） ----------------
def gen_stateful(filename, elem_id, width, height, states, align="Center", offset="8.00,8.00"):
    root, root_state, root_xml = root_block()
    comp = uid()
    ci = uid()
    parts = []
    first_state = uid()
    for idx, (name, outer, inner, tc, disabled) in enumerate(states):
        st = first_state if idx == 0 else uid()
        img_o = uid()
        img_i = uid()
        dis = ' disabled="true"' if disabled else ""
        parts.append(
            '\t\t\t\t<{name} this="{st}" name="{name}" uniqueguid="{st}" width="{w}" height="{h}" interactive="true"{dis}>\n'
            '\t\t\t\t\t<imagemetrics>\n'
            '\t\t\t\t\t\t<image this="{io}" uniqueguid="{io}" componentimage="{ci}" width="{w}" height="{h}" colour="{outer}" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
            '\t\t\t\t\t\t<image this="{ii}" uniqueguid="{ii}" componentimage="{ci}" offset="1.00,1.00" width="{iw}" height="{ih}" colour="{inner}" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
            '\t\t\t\t\t</imagemetrics>\n'
            '{text}\n'
            '\t\t\t\t</{name}>'.format(
                name=name, st=st, w=width, h=height, dis=dis,
                io=img_o, ii=img_i, iw=width - 2, ih=height - 2, ci=ci,
                outer=outer, inner=inner,
                text=component_text(12, tc, align, "body_12", offset),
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
    ).format(
        elem=elem_id, comp=comp, first=first_state, ci=ci,
        states="\n".join(parts),
    )
    content = (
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
    write(filename, content)


def gen_row():
    gen_stateful(
        "row.twui.xml", "legion_mg_row", 500, 34,
        [
            ("active", "#6F5A38FF", "#29251EFF", "#FFF8D7FF", False),
            ("hover", "#C8A55FFF", "#3F3628FF", "#FFF1D5FF", False),
            ("down", "#6F5A38FF", "#29251EFF", "#E8DABFFF", False),
            ("down_off", "#6F5A38FF", "#29251EFF", "#E8DABFFF", False),
            ("inactive", "#6F5A38FF", "#29251EFF", "#817969FF", True),
            ("selected", "#E2BE72FF", "#57462EFF", "#FFE2A3FF", False),
            ("selected_hover", "#E2BE72FF", "#57462EFF", "#FFF0CAFF", False),
            ("selected_down", "#E2BE72FF", "#57462EFF", "#FFE2A3FF", False),
            ("selected_down_off", "#E2BE72FF", "#57462EFF", "#FFE2A3FF", False),
        ],
        align="Left", offset="10.00,10.00",
    )


def gen_subrow():
    gen_stateful(
        "subrow.twui.xml", "legion_mg_subrow", 500, 26,
        [
            ("active", "#52452EFF", "#1E1C17FF", "#E8DABFFF", False),
            ("hover", "#A6864BFF", "#322B20FF", "#FFF1D5FF", False),
            ("down", "#52452EFF", "#1E1C17FF", "#E8DABFFF", False),
            ("down_off", "#52452EFF", "#1E1C17FF", "#E8DABFFF", False),
            ("inactive", "#52452EFF", "#1E1C17FF", "#817969FF", True),
            ("selected", "#A6864BFF", "#322B20FF", "#FFE2A3FF", False),
            ("selected_hover", "#A6864BFF", "#322B20FF", "#FFF0CAFF", False),
            ("selected_down", "#A6864BFF", "#322B20FF", "#FFE2A3FF", False),
            ("selected_down_off", "#A6864BFF", "#322B20FF", "#FFE2A3FF", False),
        ],
        align="Left", offset="8.00,8.00",
    )


def gen_button():
    gen_stateful(
        "button.twui.xml", "legion_mg_button", 160, 32,
        [
            ("active", "#7C653EFF", "#332D23FF", "#E8DABFFF", False),
            ("hover", "#D8B36AFF", "#4E422EFF", "#FFF1D5FF", False),
            ("down", "#7C653EFF", "#332D23FF", "#E8DABFFF", False),
            ("down_off", "#7C653EFF", "#332D23FF", "#E8DABFFF", False),
            ("inactive", "#3B352AFF", "#1E1C18FF", "#817969FF", True),
            ("selected", "#D8B36AFF", "#4E422EFF", "#FFE2A3FF", False),
            ("selected_hover", "#D8B36AFF", "#4E422EFF", "#FFF0CAFF", False),
            ("selected_down", "#D8B36AFF", "#4E422EFF", "#FFE2A3FF", False),
            ("selected_down_off", "#D8B36AFF", "#4E422EFF", "#FFE2A3FF", False),
        ],
        align="Center", offset="4.00,4.00",
    )


# ---------------- input（参考 army_templates_input.twui.xml 全量换 UUID） ----------------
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
        '\t\t<root\n'
        '\t\t\tthis="{root}"\n'
        '\t\t\tid="root"\n'
        '\t\t\ttooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{root}"\n'
        '\t\t\tcurrentstate="{root_state}"\n'
        '\t\t\tdefaultstate="{root_state}">\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<default\n'
        '\t\t\t\t\tthis="{root_state}"\n'
        '\t\t\t\t\tname="default"\n'
        '\t\t\t\t\twidth="1600"\n'
        '\t\t\t\t\theight="900"\n'
        '\t\t\t\t\tuniqueguid="{root_state}"/>\n'
        '\t\t\t</states>\n'
        '\t\t</root>\n'
        '\t\t<legion_mg_input\n'
        '\t\t\tthis="{comp}"\n'
        '\t\t\tid="legion_mg_input"\n'
        '\t\t\tpriority="155"\n'
        '\t\t\ttooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{comp}"\n'
        '\t\t\tcurrentstate="{active_state}"\n'
        '\t\t\tdefaultstate="{active_state}">\n'
        '\t\t\t<callbackwithcontextlist>\n'
        '\t\t\t\t<callback_with_context callback_id="TextInput"/>\n'
        '\t\t\t</callbackwithcontextlist>\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{ci}" uniqueguid="{ci}"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<active\n'
        '\t\t\t\t\tthis="{active_state}"\n'
        '\t\t\t\t\tname="active"\n'
        '\t\t\t\t\twidth="380"\n'
        '\t\t\t\t\theight="32"\n'
        '\t\t\t\t\tinteractive="true"\n'
        '\t\t\t\t\tuniqueguid="{active_state}">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image\n'
        '\t\t\t\t\t\t\tthis="{img_outer}"\n'
        '\t\t\t\t\t\t\tuniqueguid="{img_outer}"\n'
        '\t\t\t\t\t\t\tcomponentimage="{ci}"\n'
        '\t\t\t\t\t\t\twidth="380"\n'
        '\t\t\t\t\t\t\theight="32"\n'
        '\t\t\t\t\t\t\tcolour="#9E7E43FF"\n'
        '\t\t\t\t\t\t\tdockpoint="Center"\n'
        '\t\t\t\t\t\t\tcanresizeheight="true"\n'
        '\t\t\t\t\t\t\tcanresizewidth="true"/>\n'
        '\t\t\t\t\t\t<image\n'
        '\t\t\t\t\t\t\tthis="{img_inner}"\n'
        '\t\t\t\t\t\t\tuniqueguid="{img_inner}"\n'
        '\t\t\t\t\t\t\tcomponentimage="{ci}"\n'
        '\t\t\t\t\t\t\toffset="1.00,1.00"\n'
        '\t\t\t\t\t\t\twidth="378"\n'
        '\t\t\t\t\t\t\theight="30"\n'
        '\t\t\t\t\t\t\tcolour="#0E0B08FF"\n'
        '\t\t\t\t\t\t\tdockpoint="Center"\n'
        '\t\t\t\t\t\t\tcanresizeheight="true"\n'
        '\t\t\t\t\t\t\tcanresizewidth="true"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '\t\t\t\t\t<component_text\n'
        '\t\t\t\t\t\ttext=""\n'
        '\t\t\t\t\t\ttextvalign="Center"\n'
        '\t\t\t\t\t\ttexthalign="Left"\n'
        '\t\t\t\t\t\ttextxoffset="8.00,8.00"\n'
        '\t\t\t\t\t\ttexthbehaviour="Never split"\n'
        '\t\t\t\t\t\tfont_m_size="12"\n'
        '\t\t\t\t\t\tfont_m_colour="#FFF8D7FF"\n'
        '\t\t\t\t\t\tfont_m_leading="3"\n'
        '\t\t\t\t\t\tfontcat_name="body_12"/>\n'
        '\t\t\t\t</active>\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_input>\n'
        '\t\t<highlight\n'
        '\t\t\tthis="{hl_comp}"\n'
        '\t\t\tid="highlight"\n'
        '\t\t\tdocking="Center"\n'
        '\t\t\tcomponent_anchor_point="0.50,0.50"\n'
        '\t\t\tpriority="156"\n'
        '\t\t\ttooltipslocalised="true"\n'
        '\t\t\tuniqueguid="{hl_comp}"\n'
        '\t\t\tcurrentstate="{hl_state}"\n'
        '\t\t\tdefaultstate="{hl_state}">\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="{hl_ci}" uniqueguid="{hl_ci}"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<default\n'
        '\t\t\t\t\tthis="{hl_state}"\n'
        '\t\t\t\t\tname="default"\n'
        '\t\t\t\t\twidth="10"\n'
        '\t\t\t\t\theight="20"\n'
        '\t\t\t\t\tuniqueguid="{hl_state}">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image\n'
        '\t\t\t\t\t\t\tthis="{hl_img}"\n'
        '\t\t\t\t\t\t\tuniqueguid="{hl_img}"\n'
        '\t\t\t\t\t\t\tcomponentimage="{hl_ci}"\n'
        '\t\t\t\t\t\t\twidth="10"\n'
        '\t\t\t\t\t\t\theight="20"\n'
        '\t\t\t\t\t\t\tcolour="#FFF8D755"\n'
        '\t\t\t\t\t\t\tdockpoint="Center"\n'
        '\t\t\t\t\t\t\tcanresizeheight="true"\n'
        '\t\t\t\t\t\t\tcanresizewidth="true"/>\n'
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


# ---------------- 轻量非交互模板（icon / portrait_frame / 文本标签） ----------------
def gen_icon():
    root, root_state, root_xml = root_block()
    comp = uid()
    state = uid()
    ci = uid()
    img = uid()
    comp_xml = (
        '\t\t<legion_mg_icon this="%s" id="legion_mg_icon" priority="120" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="%s" currentstate="%s" defaultstate="%s">\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="%s" uniqueguid="%s" imagepath="ui/skins/default/1x1_blank_white.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<active this="%s" name="active" uniqueguid="%s" width="32" height="32" interactive="false">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="%s" uniqueguid="%s" componentimage="%s" width="32" height="32" colour="#FFFFFFFF" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '\t\t\t\t</active>\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_icon>'
    ) % (comp, comp, state, state, ci, ci, state, state, img, img, ci)
    content = (
        '<?xml version="1.0"?>\n'
        '<layout version="142" comment="" precache_condition="">\n'
        '\t<hierarchy>\n'
        '\t\t<root this="%s">\n'
        '\t\t\t<legion_mg_icon this="%s"/>\n'
        '\t\t</root>\n'
        '\t</hierarchy>\n'
        '\t<components>\n'
        '%s\n'
        '%s\n'
        '\t</components>\n'
        '</layout>\n'
    ) % (root, comp, comp_xml, root_xml)
    write("icon.twui.xml", content)


def gen_portrait_frame():
    root, root_state, root_xml = root_block()
    comp = uid()
    state = uid()
    ci = uid()
    img_o = uid()
    img_i = uid()
    comp_xml = (
        '\t\t<legion_mg_portrait_frame this="%s" id="legion_mg_portrait_frame" priority="120" tooltipslocalised="true"\n'
        '\t\t\tuniqueguid="%s" currentstate="%s" defaultstate="%s">\n'
        '\t\t\t<componentimages>\n'
        '\t\t\t\t<component_image this="%s" uniqueguid="%s" imagepath="ui/skins/default/1x1_blank_white.png"/>\n'
        '\t\t\t</componentimages>\n'
        '\t\t\t<states>\n'
        '\t\t\t\t<active this="%s" name="active" uniqueguid="%s" width="48" height="48" interactive="false">\n'
        '\t\t\t\t\t<imagemetrics>\n'
        '\t\t\t\t\t\t<image this="%s" uniqueguid="%s" componentimage="%s" width="48" height="48" colour="#A6864BFF" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t\t<image this="%s" uniqueguid="%s" componentimage="%s" offset="1.00,1.00" width="46" height="46" colour="#12100DFF" dockpoint="Center" canresizeheight="true" canresizewidth="true"/>\n'
        '\t\t\t\t\t</imagemetrics>\n'
        '\t\t\t\t</active>\n'
        '\t\t\t</states>\n'
        '\t\t</legion_mg_portrait_frame>'
    ) % (comp, comp, state, state, ci, ci, state, state, img_o, img_o, ci, img_i, img_i, ci)
    content = (
        '<?xml version="1.0"?>\n'
        '<layout version="142" comment="" precache_condition="">\n'
        '\t<hierarchy>\n'
        '\t\t<root this="%s">\n'
        '\t\t\t<legion_mg_portrait_frame this="%s"/>\n'
        '\t\t</root>\n'
        '\t</hierarchy>\n'
        '\t<components>\n'
        '%s\n'
        '%s\n'
        '\t</components>\n'
        '</layout>\n'
    ) % (root, comp, comp_xml, root_xml)
    write("portrait_frame.twui.xml", content)


def gen_text_only(filename, elem_id, width, height, size, colour, fontcat, offset):
    root, root_state, root_xml = root_block()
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
        text=component_text(size, colour, "Left", fontcat, offset),
    )
    content = (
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
    write(filename, content)


def gen_badge_label():
    gen_text_only("badge_label.twui.xml", "legion_mg_badge_label", 320, 24,
                  14, "#F4D9A3FF", "body_14", "4.00,4.00")


def gen_value_label():
    gen_text_only("value_label.twui.xml", "legion_mg_value_label", 320, 22,
                  12, "#D8CCB2FF", "body_12", "4.00,4.00")


if __name__ == "__main__":
    gen_panel()
    gen_header()
    gen_label()
    gen_row()
    gen_subrow()
    gen_button()
    gen_accent()
    gen_input()
    gen_icon()
    gen_portrait_frame()
    gen_badge_label()
    gen_value_label()
    print("Generated 12 twui templates in", OUT_DIR)
