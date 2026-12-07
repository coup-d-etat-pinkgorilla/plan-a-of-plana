"""Generate a name-bank fragment from an explicitly supplied enrollment, without reading name images."""
from hashlib import sha256
from io import BytesIO
from pathlib import PurePosixPath
from core.tactical_name_field import PURPOSE, SOURCE, checked_font, render_example


def build(catalog,enrollment):
    font=checked_font(catalog)
    generated=[]
    used=set()
    for key,text in enrollment:
        parts=PurePosixPath(key).parts
        if len(parts)!=4 or parts[:3]!=("templates","tactical_lobby","names") or not parts[3].endswith(".png"):
            raise ValueError("invalid name asset path")
        if key in used or any(c not in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_." for c in parts[3]):
            raise ValueError("duplicate or invalid name asset")
        used.add(key)
        with render_example(text,font) as im, BytesIO() as buf:
            im.save(buf,format="PNG")
            raw=buf.getvalue()
        row=dict(path=key,scan_kind="tactical_lobby",purpose=PURPOSE,required=True,opponent_name=text,
                 bytes=len(raw),sha256=sha256(raw).hexdigest(),source_path=SOURCE)
        generated.append((row,raw))
    if not generated:
        raise ValueError("empty name enrollment")
    return generated
