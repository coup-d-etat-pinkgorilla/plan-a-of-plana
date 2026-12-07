"""Export fixed v6 inventory detail banks/ROIs and reviewed native UI flags."""
import hashlib
import json
import math
from pathlib import Path
import shutil
import sys
from tempfile import TemporaryDirectory
from PIL import Image
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'backend'))
from tools.inventory_name_export import export_names, has_generated_names, refresh_names
from tools.inventory_icon_export import MANIFEST, bounded_read, export_icons, has_generated_icons, preview_regions, refresh_icons
from tools.recognition_asset_publication import publish
V6=ROOT.parent/'v6'
DEST=ROOT/'backend/assets/recognition/v1'

def read(path):return json.loads(path.read_text(encoding='utf-8-sig'))
def bounds(payload):
    p=payload['points_ratio']
    return dict(x1=min(v['x'] for v in p),y1=min(v['y'] for v in p),x2=max(v['x'] for v in p),y2=max(v['y'] for v in p))
def quad(payload,dx=0,dy=0):
    w,h=payload['window_rect']['width'],payload['window_rect']['height']
    pts=payload['points_client'];p=[dict(x=(v['x']+dx)/w,y=(v['y']+dy)/h) for v in pts]
    return dict(points_ratio=p,output_size=[round(math.dist(tuple(pts[0].values()),tuple(pts[1].values()))),round(math.dist(tuple(pts[1].values()),tuple(pts[2].values())))])

def build(destination,name_pack,icon_pack,use_names,use_icons,installed_source=None,name_source=None):
    assets, name_profiles=export_names(destination,name_pack,installed_source=name_source) if use_names else ([],{})
    icons=export_icons(destination,icon_pack,installed_source=installed_source) if use_icons else []
    assets.extend(icons)
    def record(path,purpose,source,identity=None):
        raw=path.read_bytes();assets.append(dict(path=path.relative_to(destination).as_posix(),scan_kind='inventory',purpose=purpose,
            required=True,bytes=len(raw),sha256=hashlib.sha256(raw).hexdigest(),source_path=source,identity_value=identity))
    def copy(source,purpose,identity):
        path=destination/'templates/inventory_f9'/source.relative_to(V6/'templates')
        path.parent.mkdir(parents=True,exist_ok=True)
        shutil.copy2(source,path);record(path,purpose,'../v6/'+source.relative_to(V6).as_posix(),identity)
        return path.relative_to(destination).as_posix()
    regions=dict(title=dict(x1=.08,y1=0,x2=.18,y2=.06),list_title=dict(x1=.53,y1=.13,x2=.59,y2=.175),sources={},profiles={},counts={})
    for source in ['item','equipment']:
        regions['sources'][source]=read(V6/f'regions/{source}_regions.json')[source]
        sourcepath=ROOT/f'debug/scanner_f9_live/{source}-initial/frame.png'
        with Image.open(sourcepath) as frame:
            for key in ['title','list_title']:
                r=regions[key];box=tuple(round(r[k]*(frame.width if k.startswith('x') else frame.height)) for k in ['x1','y1','x2','y2'])
                path=destination/f'templates/inventory_f9/{source}_{key}.png';path.parent.mkdir(parents=True,exist_ok=True)
                with frame.crop(box) as crop:crop.save(path)
                record(path,'inventory-page-template',sourcepath.relative_to(ROOT).as_posix(),source+':'+key)
    if not (use_icons and use_names):
        for directory in sorted((V6/'templates/inventory_detail').iterdir()):
            if not directory.is_dir():continue
            rois=sorted(directory.glob('*.json'))
            if not rois:continue
            profile=directory.name
            if not use_icons:
                for p in sorted(directory.glob('*.png')):copy(p,'inventory-detail-icon',profile+':'+p.stem)
            if not use_names:
                source='equipment' if profile=='equipment' else 'item'
                names=V6/'templates/inventory_detail_names'
                roi=names/('equip_name_image_region.region.json' if source=='equipment' else 'item_name_image_region.region.json')
                name_profiles[profile]=dict(source=source,icon=bounds(read(rois[0])),name=bounds(read(roi)))
                for p in sorted((names/profile).glob('*.png')):copy(p,'inventory-detail-name',profile+':'+p.stem)
    for profile,spec in sorted(name_profiles.items()):
        regions['profiles'][profile]={
            part:{key:spec[part][key] for key in ('x1','y1','x2','y2')} for part in ('icon','name')}
        regions['profiles'][profile]['source']=spec['source']
    if use_icons:preview_regions(regions,icons)
    for source,dirname in [('item','inventory_count'),('equipment','equipment_count')]:
        directory=V6/'templates'/dirname;pack={};groups=read(directory/'layout.json')['digit_groups']
        paths={p.stem:copy(p,'inventory-detail-count',source+':'+p.stem) for p in sorted(directory.glob('*.png'))}
        def cell(name,payload):
            return dict(region=quad(payload),templates={k.rsplit('_',1)[1]:v for k,v in paths.items() if k.startswith(name+'_')})
        for n in range(1,7):
            name=('e_' if source=='equipment' else '')+f'x_digit{n}';p=directory/(name+'.region.json')
            if not p.exists():continue
            row=dict(x=cell(name,read(p)),digits=[])
            group=next((g for g in groups if str(n) in g['starts']),None)
            for i in range(n):
                if group:
                    base=read(directory/(group['base_region']+'.region.json'));start=group['starts'][str(n)]
                    region=quad(base,start['x']+group['step']['x']*i-base['points_screen'][0]['x'],start['y']+group['step']['y']*i-base['points_screen'][0]['y'])
                    item=cell(group['template_region'],base);item['region']=region
                else:
                    name='digit1' if n==1 else f'digit{n}_{i+1}';p=directory/(name+'.region.json')
                    item=cell(name,read(p)) if p.exists() else dict(templates={})
                row['digits'].append(item)
            pack[str(n)]=row
        regions['counts'][source]=pack
    path=destination/'regions/inventory_detail_f9_regions.json'
    path.parent.mkdir(parents=True,exist_ok=True)
    newline = '\n' if use_icons else None
    path.write_text(json.dumps(regions,indent=2)+'\n',encoding='utf-8',newline=newline)
    record(path,'inventory-detail-regions','adapted:v6 inventory detail/count regions + F9 native UI flags')
    (destination/MANIFEST).write_text(json.dumps(dict(version=1,source_version='inventory-f9-2026-09-01',assets=assets),indent=2)+'\n',encoding='utf-8',newline=newline)
    return assets


def main(name_pack=None,icon_pack=None,*,details_only=False):
    target=DEST.resolve()
    target.mkdir(parents=True,exist_ok=True)
    manifest=target/MANIFEST
    original=bounded_read(target,MANIFEST,4_000_000) if manifest.exists() else None
    old=json.loads(original)["assets"] if original else []
    use_names=name_pack is not None or has_generated_names(old)
    use_icons=icon_pack is not None or has_generated_icons(old)
    installed_source=None
    name_source=None
    bundled=ROOT/'backend/assets/recognition/v1'
    seed=None
    if bundled.resolve()!=target and (bundled/MANIFEST).is_file():
        shipped=json.loads(bounded_read(bundled,MANIFEST,4_000_000))["assets"]
        def larger(purpose):
            return sum(r["purpose"]==purpose for r in shipped)>sum(r["purpose"]==purpose for r in old)
        if icon_pack is None and (not use_icons or larger("inventory-detail-icon")) and has_generated_icons(shipped):
            installed_source=bundled
            use_icons=True
        if name_pack is None and (not use_names or larger("inventory-detail-name")) and has_generated_names(shipped):
            name_source=bundled
            use_names=True
        if details_only and original is None and use_icons and use_names:
            seed=bounded_read(bundled,MANIFEST,4_000_000)
    with TemporaryDirectory(dir=target.parent) as temp:
        staging=Path(temp)
        expected={}
        initial=original if seed is None else seed
        initial_root=target if seed is None else bundled
        if initial is not None:
            (staging/MANIFEST).write_bytes(initial)
        for row in (old if seed is None else json.loads(seed)["assets"]):
            rel=row["path"]
            if not (staging/rel).resolve().is_relative_to(staging) or (target/rel).resolve() in expected:
                raise ValueError("Invalid or duplicate inventory path")
            blob=bounded_read(initial_root,rel,4_000_000)
            if len(blob)!=row["bytes"] or hashlib.sha256(blob).hexdigest()!=row["sha256"]:
                raise ValueError("Installed inventory asset changed: "+rel)
            dest=(target/rel).resolve()
            if not dest.is_relative_to(target) or (seed is not None and dest.exists()):
                raise ValueError("Occupied or invalid inventory output: "+rel)
            expected[dest]=blob if seed is None else None
            (staging/rel).parent.mkdir(parents=True,exist_ok=True)
            (staging/rel).write_bytes(blob)
        if details_only:
            if initial is None:
                raise ValueError("An existing inventory installation is required for a detail-only refresh")
            refresh_icons(staging,icon_pack,bundled=bundled)
            refresh_names(staging,name_pack,bundled=bundled)
            rows=json.loads((staging/MANIFEST).read_bytes())["assets"]
        else:
            rows=build(staging,name_pack,icon_pack,use_names,use_icons,installed_source,name_source)
        writes={}
        for row in rows:
            path=(target/row["path"]).resolve()
            if not path.is_relative_to(target):
                raise ValueError("Invalid inventory output path")
            if path not in expected:
                if path.exists():raise ValueError("Occupied inventory output: "+row["path"])
                expected[path]=None
            data=(staging/row["path"]).read_bytes()
            if expected[path]!=data:writes[path]=data
        publish(manifest,original,(staging/MANIFEST).read_bytes(),writes,expected_files=expected)
    print('F9 assets:',len(rows))

def render_details_from(asset_pack, labels_path=None):
    """Regenerate both detail banks, then use the existing single-manifest publication."""
    from tools.render_inventory_detail_pack import build as render_icons
    from tools.render_inventory_name_pack import build as render_names

    source = Path(asset_pack).resolve(strict=True)
    labels = read(labels_path) if labels_path is not None else None
    if labels_path is not None and not isinstance(labels, dict):
        raise ValueError('Name labels must map existing item IDs to Korean display text')
    reference = ROOT / 'backend/assets/recognition/v1'
    font = source / 'fonts/GyeonggiTitle-Bold.ttf'
    with TemporaryDirectory() as temporary:
        icon_pack = Path(temporary) / 'icons'
        name_pack = Path(temporary) / 'names'
        icon_count, icon_pin = render_icons(source, icon_pack, reference)
        name_count, name_pin = render_names(font, name_pack, labels, reference)
        main(name_pack, icon_pack, details_only=True)
    return dict(detail_icons=icon_count, name_images=name_count, icons_sha256=icon_pin, names_sha256=name_pin)


if __name__=='__main__':
    import argparse
    parser=argparse.ArgumentParser()
    parser.add_argument('--name-pack',type=Path,help='Pinned native PNG export for a clean installation')
    parser.add_argument('--icon-pack',type=Path,help='Pinned linear-alpha detail icon export')
    family=parser.add_mutually_exclusive_group()
    family.add_argument('--icons-only',action='store_true',help='Refresh detail icons in an existing F9 installation')
    family.add_argument('--names-only',action='store_true',help='Refresh detail names in an existing F9 installation')
    family.add_argument('--details-only',action='store_true',help='Update both detail banks together or initialize from the reviewed bundled F9 assets')
    family.add_argument('--render-details-from',type=Path,metavar='ASSET_PACK',
                        help='Draw icons and Korean names from the source asset pack, then publish the reviewed pair')
    parser.add_argument('--name-labels',type=Path,help='Game display text overrides for --render-details-from (JSON)')
    parser.add_argument('--destination',type=Path,default=DEST,help='Recognition v1 directory')
    args=parser.parse_args()
    DEST=args.destination
    if args.name_labels is not None and args.render_details_from is None:
        parser.error('--name-labels requires --render-details-from')
    if args.render_details_from is not None:
        if args.name_pack is not None or args.icon_pack is not None:
            parser.error('--render-details-from cannot be combined with prepared packs')
        print(json.dumps(render_details_from(args.render_details_from, args.name_labels)))
    elif args.icons_only:
        if args.name_pack:
            parser.error('--name-pack cannot be used with --icons-only')
        print('Verified detail icons:',refresh_icons(DEST,args.icon_pack,bundled=ROOT/'backend/assets/recognition/v1'))
    elif args.names_only:
        if args.icon_pack:
            parser.error('--icon-pack cannot be used with --names-only')
        print('Verified detail names:',refresh_names(DEST,args.name_pack,bundled=ROOT/'backend/assets/recognition/v1'))
    else:
        main(args.name_pack,args.icon_pack,details_only=args.details_only)
