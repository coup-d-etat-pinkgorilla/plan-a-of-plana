"""Bounded Plana baked-data reader. No Spine, constraints, extraction or writes."""
from array import array
from pathlib import Path
import hashlib,json,math,re,stat,struct

MAGIC=b'BAPLN1\0\0'
FORMAT_VERSION=1
SCALE=1_000_000_000
MAX_BUNDLE_BYTES=40_000_000
MAX_VALUES=2_000_000
FILES=frozenset({'manifest.json','geometry.json','clips.bin'})
SHA=re.compile(r'[0-9a-f]{64}\Z')
CLIP=re.compile(r'[A-Za-z0-9_:+.-]{1,96}\Z')
PIN_KEYS=('skel_sha256','atlas_text_sha256','texture_raw_sha256','texture_width',
          'texture_height','texture_format','texture_raw_bytes','mip_count')


def canonical(value):
    return (json.dumps(value,ensure_ascii=False,sort_keys=True,allow_nan=False,separators=(',',':'))+'\n').encode('utf-8')


def _pairs(rows):
    result={}
    for key,value in rows:
        if key in result:raise ValueError('duplicate Plana JSON key')
        result[key]=value
    return result


def json_value(raw):
    def invalid(_value):raise ValueError('nonfinite Plana JSON')
    value=json.loads(raw,object_pairs_hook=_pairs,parse_constant=invalid)
    def check(item):
        if isinstance(item,float) and not math.isfinite(item):raise ValueError('nonfinite Plana number')
        if isinstance(item,dict):
            for child in item.values():check(child)
        elif isinstance(item,list):
            for child in item:check(child)
    check(value);return value


def _integer(value,minimum,maximum):
    if type(value) is not int or not minimum<=value<=maximum:raise ValueError('invalid Plana integer')
    return value


def _number(value,limit=10_000_000):
    if type(value) not in (int,float) or not math.isfinite(value) or abs(value)>limit:raise ValueError('invalid Plana number')
    return value


def source_pin(source):
    if not isinstance(source,dict):raise ValueError('missing Plana source pin')
    pin={key:source.get(key) for key in PIN_KEYS}
    for key in PIN_KEYS[:3]:
        if not isinstance(pin[key],str) or not SHA.fullmatch(pin[key]):raise ValueError('invalid Plana source SHA')
    for key,maximum in [('texture_width',16384),('texture_height',16384),('texture_format',256),
                        ('texture_raw_bytes',268435456),('mip_count',32)]:
        _integer(pin[key],1,maximum)
    return pin


def source_pin_id(source):return hashlib.sha256(canonical(source_pin(source))).hexdigest()


def _color(value):
    if not isinstance(value,list) or len(value)!=4 or any(not 0<=_number(v,1)<=1 for v in value):raise ValueError('invalid Plana color')


def _geometry(value,source):
    if not isinstance(value,dict):raise ValueError('invalid Plana geometry')
    bones=value['bones'];slots=value['slots'];meshes=value['meshes']
    if not isinstance(bones,list) or not 1<=len(bones)<=2048:raise ValueError('Plana bone limit')
    if not isinstance(slots,list) or not 1<=len(slots)<=2048:raise ValueError('Plana slot limit')
    if not isinstance(meshes,list) or not 1<=len(meshes)<=8192:raise ValueError('Plana mesh limit')
    for i,bone in enumerate(bones):
        parent=bone['parent']
        if parent is not None:_integer(parent,0,i-1)
    for slot in slots:
        _integer(slot['bone'],0,len(bones)-1);_color(slot['color'])
        if type(slot['blend']) not in (str,int) or slot['blend'] not in ('normal','additive',0,1):raise ValueError('unsupported Plana blend')
    vertices=0;attachments=[set() for _ in slots]
    for i,mesh in enumerate(meshes):
        if mesh['id']!=i:raise ValueError('Plana mesh index')
        if not isinstance(mesh['attachment'],str) or not 1<=len(mesh['attachment'])<=256:raise ValueError('invalid Plana attachment name')
        index=_integer(mesh['slot'],0,len(slots)-1);attachments[index].add(mesh['attachment'])
        _color(mesh['color']);points=mesh['vertices'];vertices+=len(points)
        if not 1<=len(points)<=65535 or vertices>500000:raise ValueError('Plana vertex limit')
        if type(mesh['weighted']) is not bool:raise ValueError('Plana weight flag')
        for point in points:
            if mesh['weighted']:
                if not 1<=len(point)<=64:raise ValueError('Plana influence limit')
                weight=0
                for influence in point:
                    if len(influence)!=4:raise ValueError('Plana influence shape')
                    _integer(influence[0],0,len(bones)-1)
                    _number(influence[1]);_number(influence[2]);weight+=_number(influence[3],1)
                    if influence[3]<0:raise ValueError('negative Plana weight')
                if abs(weight-1)>1e-4:raise ValueError('Plana weight sum')
            else:
                if len(point)!=2:raise ValueError('Plana point shape')
                for v in point:_number(v)
        if len(mesh['uv'])!=len(points)*2:raise ValueError('Plana UV count')
        for v in mesh['uv']:_number(v,16)
        indices=mesh['triangles']
        if len(indices)%3 or len(indices)>4000000:raise ValueError('Plana triangle count')
        for v in indices:_integer(v,0,len(points)-1)
    page=value['atlas']['page']
    if page['size']!=[source['texture_width'],source['texture_height']]:raise ValueError('Plana page size')
    return attachments


def _read_file(root,name,maximum):
    if name not in FILES:raise ValueError('unexpected Plana member')
    path=root/name
    if (path.is_symlink() or getattr(path.stat(),'st_file_attributes',0)&stat.FILE_ATTRIBUTE_REPARSE_POINT
            or not path.is_file() or not 0<path.stat().st_size<=maximum):raise ValueError('invalid Plana member')
    return path.read_bytes()


def _read_bundle(root):
    root=Path(root)
    if root.is_symlink() or getattr(root.stat(),'st_file_attributes',0)&stat.FILE_ATTRIBUTE_REPARSE_POINT:raise ValueError('linked Plana root')
    if {p.name for p in root.iterdir()}!=FILES:raise ValueError('unexpected Plana bundle files')
    manifest=json_value(_read_file(root,'manifest.json',2_000_000))
    if (not isinstance(manifest,dict) or manifest.get('format')!='ba-plana-baked' or type(manifest.get('format_version')) is not int
            or manifest['format_version']!=1 or manifest.get('actor')!='np0035'):raise ValueError('unsupported Plana format')
    pin=source_pin(manifest['source'])
    if type(manifest.get('quantization_scale')) is not int or manifest['quantization_scale']!=SCALE or manifest.get('matrix_encoding')!='temporal-zigzag-zero-runs-v1':raise ValueError('unsupported Plana matrix encoding')
    if manifest['source_pin_id']!=source_pin_id(pin):raise ValueError('Plana source pin identity')
    members={name:_read_file(root,name,8_000_000 if name=='geometry.json' else MAX_BUNDLE_BYTES) for name in ('geometry.json','clips.bin')}
    if sum(len(v) for v in members.values())+(root/'manifest.json').stat().st_size>MAX_BUNDLE_BYTES:raise ValueError('Plana bundle size')
    for name,raw in members.items():
        if manifest['files'][name]!={'bytes':len(raw),'sha256':hashlib.sha256(raw).hexdigest()}:raise ValueError('Plana member checksum')
    if set(manifest['files'])!=set(members):raise ValueError('Plana manifest membership')
    geometry=json_value(members['geometry.json']);attachments=_geometry(geometry,pin)
    data=members['clips.bin']
    if not data.startswith(MAGIC):raise ValueError('Plana binary version')
    clips=manifest['clips']
    if not isinstance(clips,dict) or not 1<=len(clips)<=256:raise ValueError('Plana clip limit')
    end=len(MAGIC)
    for name,clip in sorted(clips.items(),key=lambda pair:pair[1]['offset']):
        if not isinstance(name,str) or not CLIP.fullmatch(name):raise ValueError('Plana clip ID')
        if _integer(clip['bone_count'],1,2048)!=len(geometry['bones']):raise ValueError('Plana bone count')
        frames=_integer(clip['frame_count'],1,4096)
        if frames*clip['bone_count']*6>MAX_VALUES:raise ValueError('Plana matrix allocation')
        offset=_integer(clip['offset'],len(MAGIC),len(data));length=_integer(clip['bytes'],8,MAX_BUNDLE_BYTES)
        if offset!=end or offset+length>len(data):raise ValueError('Plana chunk bounds')
        raw=data[offset:offset+length];end=offset+length
        if clip['sha256']!=hashlib.sha256(raw).hexdigest():raise ValueError('Plana chunk checksum')
        matrix_bytes,slot_bytes=struct.unpack_from('<II',raw)
        if 8+matrix_bytes+slot_bytes!=len(raw) or slot_bytes>4_000_000:raise ValueError('Plana chunk sections')
        if type(clip['repeat']) is not bool or type(clip['one_shot']) is not bool:raise ValueError('Plana repeat flags')
        for key in ('source_duration','duration','play_duration'):
            if key not in clip and key=='play_duration':continue
            if _number(clip[key],86400)<0:raise ValueError('negative Plana duration')
        if clip.get('play_duration',0)>clip['duration']:raise ValueError('Plana play interval')
        _integer(clip['fps'],1,240)
        base=clip['base']
        if base is not None:
            if base==name or base not in clips or clips[base]['base'] is not None:raise ValueError('Plana base chain')
            if (clips[base]['frame_count'],clips[base]['bone_count'])!=(frames,clip['bone_count']):raise ValueError('Plana base shape')
    if end!=len(data):raise ValueError('Plana trailing bytes')
    return {'root':root,'manifest':manifest,'geometry':geometry,'data':data,'attachments':attachments}


def read_bundle(root):
    try:return _read_bundle(root)
    except (KeyError,IndexError,AttributeError,TypeError,OverflowError,RecursionError,UnicodeError,struct.error) as error:
        raise ValueError('invalid Plana bundle structure') from error


def _unsigned(raw,offset):
    value=0
    for i in range(10):
        if offset>=len(raw):raise ValueError('truncated Plana varint')
        byte=raw[offset];offset+=1
        if i==9 and byte>1:raise ValueError('Plana integer overflow')
        value|=(byte&127)<<(7*i)
        if byte<128:
            if i and byte==0:raise ValueError('overlong Plana varint')
            return value,offset
    raise ValueError('overlong Plana varint')


def _decode_clip(bundle,name):
    clip=bundle['manifest']['clips'][name];data=bundle['data'][clip['offset']:clip['offset']+clip['bytes']]
    nmatrix,nslots=struct.unpack_from('<II',data);stream=data[8:8+nmatrix]
    width=clip['bone_count']*6;count=clip['frame_count']*width;values=array('q');offset=0
    while len(values)<count:
        token,offset=_unsigned(stream,offset)
        if token==0:
            run,offset=_unsigned(stream,offset)
            if not 1<=run<=count-len(values):raise ValueError('Plana zero run bounds')
            values.extend([0]*run)
        elif token==1:raise ValueError('reserved Plana token')
        else:
            zz=token-1;value=(zz>>1)^-(zz&1)
            if not -(1<<62)<value<(1<<62):raise ValueError('Plana signed delta overflow')
            values.append(value)
    if offset!=len(stream):raise ValueError('Plana matrix trailing bytes')
    if any(abs(v)>=10_000_000*SCALE for v in values[:width]):raise ValueError('Plana initial matrix magnitude')
    for i in range(width,count):
        value=values[i]+values[i-width]
        if abs(value)>=10_000_000*SCALE:raise ValueError('Plana matrix magnitude')
        values[i]=value
    if clip['base'] is not None:
        base=decode_clip(bundle,clip['base'])['quantized']
        for i in range(count):
            value=values[i]+base[i]
            if abs(value)>=10_000_000*SCALE:raise ValueError('Plana composed magnitude')
            values[i]=value
    slots=json_value(data[8+nmatrix:])
    if not isinstance(slots,list) or len(slots)!=clip['frame_count']:raise ValueError('Plana slot frame count')
    for frame,changes in enumerate(slots):
        seen=set()
        if not isinstance(changes,list) or len(changes)>len(bundle['geometry']['slots']):raise ValueError('Plana slot changes')
        for row in changes:
            index=_integer(row['slot'],0,len(bundle['geometry']['slots'])-1)
            if index in seen:raise ValueError('duplicate Plana slot change')
            seen.add(index);_color(row['rgba'])
            if row['attachment'] is not None and row['attachment'] not in bundle['attachments'][index]:raise ValueError('unknown Plana attachment')
        if frame==0 and len(seen)!=len(bundle['geometry']['slots']):raise ValueError('missing initial Plana slot state')
    return {'quantized':values,'slot_changes':slots,'frame_count':clip['frame_count'],'bone_count':clip['bone_count']}


def decode_clip(bundle,name):
    try:return _decode_clip(bundle,name)
    except (KeyError,IndexError,AttributeError,TypeError,OverflowError,RecursionError,UnicodeError,struct.error) as error:
        raise ValueError('invalid Plana clip structure') from error
