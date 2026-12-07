from copy import deepcopy
from pathlib import Path
import hashlib,json,struct,tempfile,unittest
from core.plana_baked import MAGIC,SCALE,canonical,decode_clip,read_bundle
from tests.plana_fixture import fixture


class PlanaBakedV1Tests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory(prefix='synthetic-plana-baked-');self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name)/'bundle';self.manifest=fixture(self.root)

    def rewrite(self,manifest=None,data=None):
        manifest=deepcopy(manifest or self.manifest)
        if data is not None:
            (self.root/'clips.bin').write_bytes(data)
            manifest['files']['clips.bin']={'bytes':len(data),'sha256':hashlib.sha256(data).hexdigest()}
        (self.root/'manifest.json').write_bytes(canonical(manifest))

    def test_independent_expected_translation_and_shared_base_are_exact(self):
        bundle=read_bundle(self.root)
        for name,y in [('src:Idle_01',0),('hold:00',2)]:
            decoded=decode_clip(bundle,name)
            for frame,x in enumerate((1,2,3)):
                matrix=[v/SCALE for v in decoded['quantized'][frame*6:(frame+1)*6]]
                self.assertEqual([1,0,x,0,1,y],matrix)
                actual=[[matrix[0]*a+matrix[1]*b+matrix[2],matrix[3]*a+matrix[4]*b+matrix[5]] for a,b in ((0,0),(1,0),(0,1))]
                self.assertEqual([[x,y],[x+1,y],[x,y+1]],actual)

    def test_output_is_deterministic(self):
        second=Path(self.temp.name)/'second';fixture(second)
        for name in ('manifest.json','geometry.json','clips.bin'):
            self.assertEqual((self.root/name).read_bytes(),(second/name).read_bytes())

    def test_version_source_checksum_bounds_and_allocation_are_rejected(self):
        bad=[]
        for key,value in [('format_version',0),('source_pin_id','d'*64),('quantization_scale',1000),('matrix_encoding','unknown')]:
            item=deepcopy(self.manifest);item[key]=value;bad.append(item)
        item=deepcopy(self.manifest);item['clips']['hold:00']['offset']-=1;bad.append(item)
        item=deepcopy(self.manifest);item['clips']['hold:00']['frame_count']=4096;bad.append(item)
        item=deepcopy(self.manifest);item['files']['clips.bin']['sha256']='0'*64;bad.append(item)
        item=deepcopy(self.manifest);item['clips']['hold:00']['duration']=-1;bad.append(item)
        for item in bad:
            with self.subTest(item=item),self.assertRaises(ValueError):
                self.rewrite(item);read_bundle(self.root)

    def test_binary_truncation_and_trailing_bytes_are_rejected_even_with_updated_file_pin(self):
        raw=(self.root/'clips.bin').read_bytes()
        for data in (raw[:-1],raw+b'\0',b'BAPLN0\0\0'+raw[8:]):
            with self.subTest(length=len(data)),self.assertRaises(ValueError):
                self.rewrite(data=data);read_bundle(self.root)

    def test_malformed_run_and_nonminimal_varint_are_rejected(self):
        original=(self.root/'clips.bin').read_bytes()
        # Replace the sole first chunk and its slot JSON; adjust all pins/ranges
        # so the decoder must reject the malformed numeric stream itself.
        clip=self.manifest['clips']['src:Idle_01'];chunk=original[clip['offset']:clip['offset']+clip['bytes']]
        nmatrix,nslots=struct.unpack_from('<II',chunk);slots=chunk[8+nmatrix:]
        for matrix in (b'\0\0',b'\0\x7f',b'\x80\0',b'\1',b'\x80'*11):
            with self.subTest(matrix=matrix),self.assertRaises(ValueError):
                payload=struct.pack('<II',len(matrix),len(slots))+matrix+slots;data=MAGIC+payload
                manifest=deepcopy(self.manifest);manifest['clips']={'src:Idle_01':{**clip,'offset':8,'bytes':len(payload),
                    'sha256':hashlib.sha256(payload).hexdigest()}}
                self.rewrite(manifest,data);decode_clip(read_bundle(self.root),'src:Idle_01')

    def test_extra_texture_is_rejected(self):
        (self.root/'texture.png').write_bytes(b'synthetic prohibited bundled texture')
        with self.assertRaises(ValueError):read_bundle(self.root)

    def test_nonfinite_geometry_and_malformed_json_roots_are_rejected(self):
        raw=(self.root/'geometry.json').read_bytes()
        for bad in (b'[]',raw.replace(b'"bones":',b'"nan":NaN,"bones":',1)):
            manifest=deepcopy(self.manifest)
            manifest['files']['geometry.json']={'bytes':len(bad),'sha256':hashlib.sha256(bad).hexdigest()}
            (self.root/'geometry.json').write_bytes(bad);self.rewrite(manifest)
            with self.assertRaises(ValueError):read_bundle(self.root)
        for bad in (b'[]',b'null',b'"bad"'):
            (self.root/'manifest.json').write_bytes(bad)
            with self.assertRaises(ValueError):read_bundle(self.root)

    def test_invalid_slot_rows_are_bounded_even_with_recomputed_hashes(self):
        original=(self.root/'clips.bin').read_bytes();clip=self.manifest['clips']['src:Idle_01']
        chunk=original[clip['offset']:clip['offset']+clip['bytes']]
        size,_=struct.unpack_from('<II',chunk);matrix=chunk[8:8+size]
        for changes in ([[None],[],[]],[[{'slot':0,'rgba':[1,1,1,1],'attachment':[]}],[],[]]):
            slots=canonical(changes);payload=struct.pack('<II',size,len(slots))+matrix+slots
            manifest=deepcopy(self.manifest);manifest['clips']={'src:Idle_01':{**clip,'offset':8,'bytes':len(payload),
                'sha256':hashlib.sha256(payload).hexdigest()}}
            self.rewrite(manifest,MAGIC+payload)
            with self.assertRaises(ValueError):decode_clip(read_bundle(self.root),'src:Idle_01')


if __name__=='__main__':unittest.main()
