"""NP0035 display assets made from the user's installed client (R-44); immutable cache publication.

No baked bundle ships (packaging rule 9). Preparation reads the installed skeleton, atlas and texture (read only, never
copied), checks them against a verified source pin, decodes the texture and runs the converter (``core.plana_clean``,
R-48: written from the public format documents only, see docs/plana-converter/) to write the motion bundle
(ba-plana-baked v1). Each generation is written to a stage folder, validated, renamed once and selected by one atomic
``current.json`` replace. Anything missing, changed, cancelled or corrupt leaves the dialogue-only path.

The converter runs on its own daemon thread. A cancel is answered at once; the running bake is told to stop and its
stage is thrown away by that thread when it ends. Only one bake runs per process: the next preparation waits for an
earlier one to end, and removes stage folders a closed app left behind only inside the cache root.
"""
from io import BytesIO
from pathlib import Path,PurePosixPath
import hashlib,os,re,stat,threading,time
from uuid import uuid4
from core.plana_baked import FILES as MOTION_FILES,canonical,json_value,read_bundle,source_pin,source_pin_id

# Bump when the converter's output bytes change for the same source: older generations stop being ready.
# 1 = the R-44 producer (never released), 2 = core.plana_clean (R-48).
PRODUCER_VERSION=2

# Verified installed source (8 keys; hashes and sizes only, no game bytes): KR client NP0035, Spine 4.2.33.
# core.plana_clean checks the same pin and refuses any other source; a new client revision ends dialogue-only.
SUPPORTED_SOURCES=(
    {'skel_sha256':'057e67b3832098958459cc0ae713f8eb815880009994ecb42b6f693778786fa3',
     'atlas_text_sha256':'eaac5acc3206141fc0a6d1f7eceebcbb29fe0ecf97d79ac8e185ed0907109314',
     'texture_raw_sha256':'e9dfc6f9cbdd012551df865e7a291738aca398683fd3af19d5a78ae7cadc4075',
     'texture_width':2048,'texture_height':2048,'texture_format':25,'texture_raw_bytes':4194304,'mip_count':1},
)

# Held from the wait before a bake until the bake thread ends, so two bakes never run at once.
_BAKE_SLOT=threading.Lock()

OWNER={'owner':'ba-planner-plana-cache','format_version':2}
CACHE_FORMAT='ba-plana-user-assets'
CACHE_FORMAT_VERSION=2
GENERATION=re.compile(r'[0-9a-f]{64}-[0-9a-f]{16}(?:-[0-9a-f]{8})?\Z')
REASONS=frozenset({'ready','bundle_missing','bundle_invalid','installation_missing','assets_not_prepared',
    'installation_changed','cache_invalid','cache_unowned','installed_source_mismatch','preparation_failed','cancelled'})
IMAGE_FILES=('texture.png','atlas.txt')


class _OlderProducer(Exception):
    """A complete generation made by another producer version or clip set; prepare makes a new one."""


MOTION=('motion/manifest.json','motion/geometry.json','motion/clips.bin')
LIMITS={'texture.png':32_000_000,'atlas.txt':4_000_000,'motion/manifest.json':2_000_000,
        'motion/geometry.json':8_000_000,'motion/clips.bin':40_000_000}


def _linked(path):
    return path.is_symlink() or bool(getattr(path.stat(),'st_file_attributes',0)&stat.FILE_ATTRIBUTE_REPARSE_POINT)


def _read(path,maximum):
    if _linked(path) or not path.is_file() or not 0<path.stat().st_size<=maximum:raise ValueError('invalid Plana cache member')
    return path.read_bytes()


def _stats(path):
    if _linked(path) or not path.is_file():raise ValueError('invalid installed Plana member')
    row=path.stat();return {'bytes':row.st_size,'mtime_ns':row.st_mtime_ns,'ctime_ns':row.st_ctime_ns,'ino':row.st_ino}


def _relative(root,name):
    if not isinstance(name,str) or '\\' in name or ':' in name:raise ValueError('invalid installed member name')
    parts=PurePosixPath(name).parts
    if not parts or PurePosixPath(name).is_absolute() or any(p in ('.','..','') for p in parts):raise ValueError('invalid installed member path')
    result=root.joinpath(*parts)
    if not result.resolve().is_relative_to(root.resolve()):raise ValueError('installed member escaped root')
    return result


def _atomic(path,value):
    temporary=path.with_name('.'+path.name+'.'+uuid4().hex+'.tmp')
    try:
        with temporary.open('xb') as stream:stream.write(canonical(value));stream.flush();os.fsync(stream.fileno())
        os.replace(temporary,path)
    finally:
        if temporary.exists():temporary.unlink()


def _rename_dir(source,target,waits=(0.05,0.1,0.2,0.4,0.8,1.6)):
    """Windows: a scanner may still hold a just-written file open, and the directory rename then fails with
    WinError 5 (seen 11-27 08:12 on the converter's own rename). Retry briefly, then let the last error through."""
    for wait in waits:
        try:return os.rename(source,target)
        except PermissionError:time.sleep(wait)
    return os.rename(source,target)


def _fsync_write(path,raw):
    with path.open('xb') as stream:stream.write(raw);stream.flush();os.fsync(stream.fileno())


def installed_np0035(game):
    """Only the existing exact keyless addresses. Skeleton/atlas bytes stay in memory; nothing original is copied."""
    import UnityPy
    from core.recognition_asset_extract import resource_dir,AddressablesCatalog,_bundle_file
    resources=resource_dir(game);catalog_path=resources/'Catalog/Windows/catalog_Windows.bytes'
    catalog=AddressablesCatalog(catalog_path.read_bytes())
    prefix='assets/_mx/spinecharacters/np0035_spr/np0035_spr'
    keys={'skeleton':prefix+'.skel.bytes','atlas':prefix+'.atlas.txt','texture':prefix+'.png'}
    bundles={kind:catalog.bundle_for(key) for kind,key in keys.items()}
    if not all(bundles.values()):raise ValueError('NP0035 address missing')
    paths={name:_bundle_file(resources,name) for name in set(bundles.values())}
    watched=[catalog_path,*paths.values()]
    before={p.relative_to(game).as_posix():_stats(p) for p in watched}
    environments={name:UnityPy.load(str(path)) for name,path in paths.items()}
    text={};texture=None
    for kind,bundle in bundles.items():
        matches=[]
        for obj in environments[bundle].objects:
            if kind in ('skeleton','atlas') and obj.type.name=='TextAsset':
                asset=obj.read();expected='NP0035_spr.'+('skel' if kind=='skeleton' else 'atlas')
                if asset.m_Name==expected:
                    raw=asset.m_Script;matches.append(raw.encode('utf-8','surrogateescape') if isinstance(raw,str) else bytes(raw))
            elif kind=='texture' and obj.type.name=='Texture2D':
                asset=obj.read()
                if asset.m_Name=='NP0035_spr':matches.append(asset)
        if len(matches)!=1:raise ValueError('ambiguous NP0035 asset')
        if kind=='texture':texture=matches[0]
        else:text[kind]=matches[0]
    raw=texture.get_image_data()
    pin={'skel_sha256':hashlib.sha256(text['skeleton']).hexdigest(),
         'atlas_text_sha256':hashlib.sha256(text['atlas']).hexdigest(),
         'texture_raw_sha256':hashlib.sha256(raw).hexdigest(),'texture_width':texture.m_Width,
         'texture_height':texture.m_Height,'texture_format':int(texture.m_TextureFormat),
         'texture_raw_bytes':len(raw),'mip_count':texture.m_MipCount}
    def png():
        original=texture.image;image=original.convert('RGBA')
        try:
            output=BytesIO();image.save(output,format='PNG',compress_level=6,optimize=False);return output.getvalue()
        finally:
            image.close();original.close()
    if any(_stats(_relative(game,n))!=row for n,row in before.items()):raise ValueError('installed NP0035 changed')
    return {'source':pin,'skeleton':text['skeleton'],'atlas':text['atlas'],'png':png,'installed_files':before}


def _default_producer(skeleton,atlas,source_json,destination,*,selection,should_cancel):
    from core.plana_clean import bake
    return bake(skeleton,atlas,source_json,destination,selection=selection,should_cancel=should_cancel)


def _take_bake_slot(check):
    # An earlier cancelled bake may still be ending; wait for it, still answering a cancel of this preparation.
    while not _BAKE_SLOT.acquire(timeout=0.05):check()


class PlanaAssetsService:
    def __init__(self,cache_root,*,game_finder,extractor=installed_np0035,producer=None,supported=None,
                 producer_version=None,clip_set='tutorial'):
        self.cache_root=Path(cache_root);self.game_finder=game_finder;self.extractor=extractor
        self.producer=producer or _default_producer
        self.supported=tuple(source_pin(s) for s in (supported if supported is not None else SUPPORTED_SOURCES))
        if not self.supported:raise ValueError('no supported Plana source')
        self.producer_version=producer_version if producer_version is not None else PRODUCER_VERSION
        if clip_set not in ('tutorial','full'):raise ValueError('unknown Plana clip set')
        self.clip_set=clip_set;self._verified=None

    def enabled(self):return True

    def _expected(self,pin_id=None):
        for source in self.supported:
            if pin_id is None or source_pin_id(source)==pin_id:return source,source_pin_id(source)
        return None,None

    def _game(self):
        try:
            path=self.game_finder()
            return Path(path).resolve() if path is not None and Path(path).is_dir() else None
        except (OSError,ValueError):return None

    def _receipt(self,name):
        try:
            value=json_value(_read(self.cache_root/name,128000))
            return value if isinstance(value,dict) else {}
        except (OSError,ValueError,TypeError):return {}

    def _unchanged(self,game,receipt):
        files=receipt.get('installed_files')
        if not isinstance(files,dict) or not 1<=len(files)<=8:return False
        try:return all(_stats(_relative(game,n))==row for n,row in files.items())
        except (OSError,ValueError,TypeError):return False

    def _cached(self,pointer,expected):
        name=pointer.get('generation')
        if not isinstance(name,str) or not GENERATION.fullmatch(name) or not name.startswith(expected+'-'):raise ValueError('Plana generation name')
        root=self.cache_root/name
        if _linked(root) or not root.resolve().is_relative_to(self.cache_root.resolve()):raise ValueError('Plana cache path')
        if {p.name for p in root.iterdir()}!={'manifest.json','texture.png','atlas.txt','motion'}:raise ValueError('Plana cache membership')
        motion=root/'motion'
        if _linked(motion) or not motion.is_dir() or {p.name for p in motion.iterdir()}!=set(MOTION_FILES):raise ValueError('Plana motion membership')
        members=['manifest.json',*IMAGE_FILES,*MOTION]
        stats=tuple((n,tuple(_stats(root/n).values())) for n in members)
        if self._verified is not None and self._verified[0]==(name,stats):return self._verified[1]
        manifest=json_value(_read(root/'manifest.json',128000))
        if (not isinstance(manifest,dict) or manifest.get('format')!=CACHE_FORMAT or type(manifest.get('format_version')) is not int
                or manifest['format_version']!=CACHE_FORMAT_VERSION):raise ValueError('Plana cache format')
        if manifest.get('source_pin_id')!=expected or source_pin_id(manifest['source'])!=expected:raise ValueError('Plana cache pin')
        if manifest.get('producer_version')!=self.producer_version or manifest.get('clip_set')!=self.clip_set:raise _OlderProducer('older Plana producer')
        if set(manifest['files'])!=set(IMAGE_FILES)|set(MOTION):raise ValueError('Plana cache file list')
        files={}
        for member in (*IMAGE_FILES,*MOTION):
            raw=_read(root/member,LIMITS[member])
            pin={'bytes':len(raw),'sha256':hashlib.sha256(raw).hexdigest()}
            if manifest['files'][member]!=pin:raise ValueError('Plana cache checksum')
            files[member]={'path':str((root/member).resolve()),**pin}
        bundle=read_bundle(motion)
        if bundle['manifest']['source_pin_id']!=expected:raise ValueError('Plana motion pin')
        self._verified=((name,stats),(manifest,files))
        return manifest,files

    def status(self):
        source,expected=self._expected()
        result={'format_version':1,'state':'missing','reason':'assets_not_prepared','source_pin_id':expected,
                'expected_source':source,'actual_source':None,'required':2,'available':0,'failed':None,
                'bundle':None,'texture':None,'atlas':None}
        game=self._game()
        if game is None:return {**result,'reason':'installation_missing'}
        last=self._receipt('last-attempt.json')
        if last.get('state')=='pin_mismatch' and self._unchanged(game,last):
            try:actual=source_pin(last['actual_source'])
            except (KeyError,ValueError,TypeError):return {**result,'reason':'cache_invalid','failed':2}
            return {**result,'state':'pin_mismatch','reason':'installed_source_mismatch','actual_source':actual,'failed':2}
        pointer=self._receipt('current.json');pinned=pointer.get('source_pin_id')
        source,expected=self._expected(pinned) if isinstance(pinned,str) else (None,None)
        # No pointer, or one for a source this build no longer supports: prepare from the installation.
        if expected is None:return result
        result.update(source_pin_id=expected,expected_source=source)
        if not self._unchanged(game,pointer):return {**result,'reason':'installation_changed'}
        try:
            if _linked(self.cache_root):raise ValueError('linked Plana cache root')
            if json_value(_read(self.cache_root/'owner.json',1000))!=OWNER:raise ValueError('Plana cache owner')
            manifest,files=self._cached(pointer,expected)
        except _OlderProducer:return result
        except (OSError,ValueError,KeyError,TypeError):return {**result,'reason':'cache_invalid','failed':2}
        result.update(state='ready',reason='ready',actual_source=source,available=2,failed=0,
                      bundle={'manifest_path':files['motion/manifest.json']['path'],'geometry_path':files['motion/geometry.json']['path'],
                              'clips_path':files['motion/clips.bin']['path']},
                      texture={**files['texture.png'],'width':source['texture_width'],'height':source['texture_height']},
                      atlas=files['atlas.txt'])
        return result

    def _owned_root(self):
        root=self.cache_root
        if root.exists():
            if _linked(root):raise ValueError('linked Plana cache root')
            owner=root/'owner.json'
            if owner.exists():
                if json_value(_read(owner,1000))!=OWNER:raise ValueError('unowned Plana cache')
            elif any(root.iterdir()):raise ValueError('unowned Plana cache')
        root.mkdir(parents=True,exist_ok=True)
        if not (root/'owner.json').exists():
            with (root/'owner.json').open('xb') as stream:stream.write(canonical(OWNER))

    @staticmethod
    def _remove_stage(stage,root):
        # Delete only our known temporary members, never an unknown tree.
        if stage is None or not stage.exists() or _linked(stage) or stage.resolve().parent!=root.resolve():return
        # plana_clean writes its three files into a '.ow-l-*' folder beside the destination, then renames it.
        for temporary in stage.glob('.ow-l-*'):
            if _linked(temporary) or not temporary.is_dir():continue
            for name in MOTION_FILES:
                p=temporary/name
                if p.is_file() or p.is_symlink():p.unlink()
            try:temporary.rmdir()
            except OSError:pass
        motion=stage/'motion'
        if motion.is_dir() and not _linked(motion):
            for name in MOTION_FILES:
                p=motion/name
                if p.is_file() or p.is_symlink():p.unlink()
            try:motion.rmdir()
            except OSError:pass
        for name in ('texture.png','atlas.txt','manifest.json'):
            p=stage/name
            if p.is_file() or p.is_symlink():p.unlink()
        try:stage.rmdir()
        except OSError:pass

    def _bake(self,skeleton,atlas,actual,stage,cancelled):
        """Run the converter on a daemon thread that owns the bake slot until it ends.

        Returns False when the caller cancelled first: the thread then owns the stage, tells the converter to stop
        and removes the stage when it ends. Nothing it made is published. A closed app is not held by the thread.
        """
        done=threading.Event();abandoned=threading.Event();handover=threading.Lock();outcome={}
        def run():
            try:
                outcome['manifest']=self.producer(skeleton,atlas,canonical(actual),stage/'motion',
                                                  selection=self.clip_set,should_cancel=abandoned.is_set)
            except BaseException as error:  # reported to the waiting preparation, or dropped once abandoned
                outcome['error']=error
            finally:
                try:
                    with handover:
                        done.set()
                        if abandoned.is_set():self._remove_stage(stage,self.cache_root)
                finally:_BAKE_SLOT.release()
        try:threading.Thread(target=run,name='plana-bake',daemon=True).start()
        except BaseException:
            _BAKE_SLOT.release();raise
        while not done.wait(0.05):
            if cancelled():
                with handover:
                    if not done.is_set():abandoned.set();return False
                break
        if 'error' in outcome:raise outcome['error']
        return True

    def _record_failure(self,step,error):
        """Keep why a preparation failed (step and exception type only: messages can hold local paths)."""
        try:
            if _linked(self.cache_root) or json_value(_read(self.cache_root/'owner.json',1000))!=OWNER:return
            _,expected=self._expected()
            _atomic(self.cache_root/'last-attempt.json',{'format_version':2,'source_pin_id':expected,'state':'missing',
                'reason':'preparation_failed','actual_source':None,'installed_files':{},
                'error':{'step':step,'type':type(error).__name__}})
        except (OSError,ValueError,TypeError):pass

    def prepare(self,game,progress,*,cancelled=lambda:False):
        from core.scanner_session import ScannerError
        stage=None;slot=False;step='start'
        def check():
            if cancelled():raise ScannerError('asset_prepare_cancelled','asset preparation was cancelled')
        def publish(pointer,actual):
            check()
            _atomic(self.cache_root/'last-attempt.json',{**pointer,'state':'ready','reason':'ready','actual_source':actual})
            check()
            _atomic(self.cache_root/'current.json',pointer)
        def failed(reason,state='missing',actual=None,installed_files=None):
            self._owned_root();_,expected=self._expected()
            _atomic(self.cache_root/'last-attempt.json',{'format_version':2,'source_pin_id':expected,'state':state,
                'reason':reason,'actual_source':actual,'installed_files':installed_files or {}})
            progress(2,2)
            return {'state':state,'reason':reason,'created':0,'reused':0,'available':0,'failed':2}
        try:
            check();progress(0,2)
            if self.status()['state']=='ready':
                progress(2,2);return {'state':'ready','reason':'ready','created':0,'reused':2,'available':2,'failed':0}
            if game is None:return failed('installation_missing')
            step='cache_root';self._owned_root()
            step='wait';_take_bake_slot(check);slot=True
            # A closed app can leave our stage behind; holding the bake slot means no bake is using one now.
            for leftover in self.cache_root.glob('.plana-stage-*'):self._remove_stage(leftover,self.cache_root)
            step='extract';game=Path(game).resolve();loaded=self.extractor(game);actual=source_pin(loaded['source']);check()
            source,expected=self._expected(source_pin_id(actual))
            if expected is None:
                return failed('installed_source_mismatch','pin_mismatch',actual,loaded['installed_files'])
            pointer={'format_version':2,'source_pin_id':expected,'clip_set':self.clip_set,'installed_files':loaded['installed_files']}
            # Same verified source and a complete current-producer generation: select it again without decoding.
            for candidate in sorted(self.cache_root.glob(expected+'-*')):
                try:self._cached({**pointer,'generation':candidate.name},expected)
                except (OSError,ValueError,KeyError,TypeError,_OlderProducer):continue
                pointer['generation']=candidate.name;publish(pointer,actual);progress(2,2)
                return {'state':'ready','reason':'ready','created':0,'reused':2,'available':2,'failed':0}
            step='decode';skeleton=loaded['skeleton'];atlas=loaded['atlas']
            if not isinstance(skeleton,bytes) or not isinstance(atlas,bytes):raise ValueError('invalid Plana source bytes')
            if hashlib.sha256(atlas).hexdigest()!=actual['atlas_text_sha256']:raise ValueError('Plana atlas bytes changed')
            if hashlib.sha256(skeleton).hexdigest()!=actual['skel_sha256']:raise ValueError('Plana skeleton bytes changed')
            png=loaded['png']();check()
            if not isinstance(png,bytes):raise ValueError('invalid decoded Plana texture')
            from PIL import Image
            with Image.open(BytesIO(png)) as image:
                if image.format!='PNG' or image.size!=(actual['texture_width'],actual['texture_height']):raise ValueError('Plana texture dimensions')
                image.verify()
            stage=self.cache_root/('.plana-stage-'+uuid4().hex);stage.mkdir()
            _fsync_write(stage/'texture.png',png);_fsync_write(stage/'atlas.txt',atlas);check()
            progress(1,2)
            step='bake';slot=False  # the bake thread releases the slot when it ends
            if not self._bake(skeleton,atlas,actual,stage,cancelled):
                stage=None  # the bake thread removes it
                raise ScannerError('asset_prepare_cancelled','asset preparation was cancelled')
            check()
            step='verify';bundle=read_bundle(stage/'motion')
            if bundle['manifest']['source_pin_id']!=expected:raise ValueError('Plana motion pin')
            files={}
            for member in (*IMAGE_FILES,*MOTION):
                with (stage/member).open('rb+') as stream:
                    raw=stream.read();os.fsync(stream.fileno())
                files[member]={'bytes':len(raw),'sha256':hashlib.sha256(raw).hexdigest()}
            manifest={'format':CACHE_FORMAT,'format_version':CACHE_FORMAT_VERSION,'source_pin_id':expected,'source':actual,
                      'producer_version':self.producer_version,'clip_set':self.clip_set,'files':files}
            _fsync_write(stage/'manifest.json',canonical(manifest))
            if not self._unchanged(game,{'installed_files':loaded['installed_files']}):raise ValueError('installed Plana source changed')
            progress(2,2);check()
            step='publish';generation=expected+'-'+hashlib.sha256(canonical(manifest)).hexdigest()[:16]
            if (self.cache_root/generation).exists():generation+='-'+uuid4().hex[:8]
            _rename_dir(stage,self.cache_root/generation);stage=None
            pointer['generation']=generation
            publish(pointer,actual)
            return {'state':'ready','reason':'ready','created':2,'reused':0,'available':2,'failed':0}
        except ScannerError as error:
            if error.code=='asset_prepare_cancelled':raise
            self._record_failure(step,error)
            return {'state':'missing','reason':'preparation_failed','created':0,'reused':0,'available':0,'failed':2}
        except Exception as error:
            self._record_failure(step,error)
            return {'state':'missing','reason':'preparation_failed','created':0,'reused':0,'available':0,'failed':2}
        finally:
            try:self._remove_stage(stage,self.cache_root)
            finally:
                if slot:_BAKE_SLOT.release()  # even if cleanup fails, a later preparation must not wait forever
