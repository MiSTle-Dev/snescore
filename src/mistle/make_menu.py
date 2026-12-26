"""Generate the MiSTle menu ROMs for boards with and without Super FX."""

import gzip
from pathlib import Path
import xml.etree.ElementTree as ET

directory = Path(__file__).parent


def write_rom(name, xml):
    data = gzip.compress(xml, compresslevel=9, mtime=0)
    if len(data) > 1024:
        raise ValueError(f"{name} exceeds the 1024-byte menu ROM")
    (directory / name).write_text("".join(f"{byte:02x}\n" for byte in data))


xml = (directory / "snes.xml").read_bytes()
menu = ET.fromstring(xml)
settings = menu.find(".//menu[@label='Settings']")
turbo = settings.find("list[@id='T']")
write_rom("snes_gsu_xml.hex", xml)
settings.remove(turbo)
write_rom("snes_xml.hex", ET.tostring(menu, encoding="utf-8", xml_declaration=True))
