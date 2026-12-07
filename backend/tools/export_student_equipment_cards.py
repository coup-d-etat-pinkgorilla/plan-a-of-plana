"""Compose both student equipment card layouts using the game's gray sprite and full equipment artwork."""
import argparse
from contextlib import ExitStack
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from PIL import Image


FAMILIES=("Badge","Bag","Charm","Gloves","Hairpin","Hat","Necklace","Shoes","Watch")
LANCZOS=Image.Resampling.LANCZOS


def export(pack, destination, *, scanner=False):
    data=json.loads((pack/"manifest.json").read_bytes())
    gray=data["sprites"]["Card_Item_Bg_N"]
    if destination.exists():
        raise FileExistsError(destination)
    root=pack.resolve()
    sprite=(pack/gray["path"]).resolve()
    if not sprite.is_relative_to(root):
        raise ValueError("gray sprite is outside the source pack")
    raw=sprite.read_bytes()
    if sha256(raw).hexdigest()!=gray["sha256"]:
        raise ValueError("gray sprite changed")
    rows=[]
    with ExitStack() as stack:
        source=stack.enter_context(Image.open(BytesIO(raw)))
        if source.size!=(256,210) or source.format!="PNG":
            raise ValueError("unreviewed gray background geometry")
        background=stack.enter_context(source.convert("RGBA"))
        archives=[stack.enter_context(ZipFile(z)) for z in sorted(pack.glob("icons-*.zip"))]
        tmp=stack.enter_context(TemporaryDirectory(dir=destination.parent))
        output=Path(tmp)/"cards"
        output.mkdir()
        for family in FAMILIES:
            sheet=stack.enter_context(Image.new("RGBA",(1520,800))) if scanner else None
            for number in range(1,11):
                key=f"Equipment_Icon_{family}_Tier{number}"
                spec=data["icons"][key]
                icon_path=(pack/spec["path"]).resolve()
                if not icon_path.is_relative_to(root):
                    raise ValueError("equipment artwork is outside the source pack")
                if icon_path.is_file():
                    raw=icon_path.read_bytes()
                else:
                    owner,=[z for z in archives if spec["path"] in z.NameToInfo]
                    raw=owner.read(spec["path"])
                if sha256(raw).hexdigest()!=spec["sha256"]:
                    raise ValueError(f"equipment artwork changed for {key}")
                with Image.open(BytesIO(raw)) as source, source.convert("RGBA") as icon:
                    if source.format!="PNG" or source.size!=(304,240):
                        raise ValueError(f"unreviewed icon geometry for {key}")
                    for layout,card_size,icon_size in (("native",icon.size,icon.size),("basic",(200,160),(199,157))):
                        with background.resize(card_size,LANCZOS) as card,icon.resize(icon_size,LANCZOS) as art:
                            card.alpha_composite(art)
                            if sheet is None:
                                file=output/f"{family}-T{number}-{layout}.png"
                                card.save(file)
                                rows.append(dict(file=file.name,layout=layout,size=list(card_size),source=key,
                                                 source_sha256=spec["sha256"],sha256=sha256(file.read_bytes()).hexdigest()))
                            else:
                                x=((number-1)%5)*304
                                y=((number-1)//5)*400+(240 if layout=="basic" else 0)
                                sheet.paste(card,(x,y))
            if sheet is not None:
                file=output/(family+".png")
                sheet.save(file)
                sheet.close()
                content=file.read_bytes()
                rows.append(dict(path="templates/generated/student_equipment/cards/"+file.name,bytes=len(content),
                    sha256=sha256(content).hexdigest(),required=True,scan_kind="student",
                    purpose="student-equipment-combined-cards",source_path="generated:equipment-gray-card-v1/"+family))
        (output/"manifest.json").write_text(json.dumps(dict(gray_sprite="Card_Item_Bg_N",gray_sha256=gray["sha256"],
            entries=rows),indent=2)+"\n",encoding="utf8")
        output.rename(destination)


if __name__=="__main__":
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument("pack",type=Path)
    cli.add_argument("destination",type=Path)
    cli.add_argument("--scanner",action="store_true",help="Build the nine family sheets used by the student scanner")
    args=cli.parse_args()
    export(args.pack,args.destination,scanner=args.scanner)
