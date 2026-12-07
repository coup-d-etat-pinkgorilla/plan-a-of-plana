"""Synthetic producer fixture; contains no original game asset or pose data."""
from tools.plana_bake.payload import write_bundle

SOURCE={'skel_sha256':'a'*64,'atlas_text_sha256':'b'*64,'texture_raw_sha256':'c'*64,
        'texture_width':2,'texture_height':2,'texture_format':4,'texture_raw_bytes':16,'mip_count':1,
        'synthetic':True}


def fixture(root,*,source=None):
    geometry={'bones':[{'name':'root','parent':None}],
        'slots':[{'name':'body','bone':0,'setup_order':0,'blend':'normal','setup_attachment':'body','color':[1,1,1,1]}],
        'meshes':[{'id':0,'slot':0,'attachment':'body','name':'triangle','page':0,'weighted':False,
            'vertices':[[0,0],[1,0],[0,1]],'uv':[0,0,1,0,0,1],'triangles':[0,1,2],'color':[1,1,1,1]}],
        'atlas':{'page':{'size':[2,2],'file':'texture.png','pma':False}}}
    base=[[[1,0,x,0,1,0]] for x in (1,2,3)]
    overlay=[[[1,0,x,0,1,2]] for x in (1,2,3)]
    slots=[[{'slot':0,'attachment':'body','rgba':[1,1,1,1]}],[],[]]
    clips=[{'id':'src:Idle_01','frames':base,'slot_changes':slots,'store_base':True,
            'kind':'idle','source_clip':'Idle_01','source_duration':2/30,'duration':2/30,'repeat':True,'one_shot':False},
           {'id':'hold:00','frames':overlay,'slot_changes':slots,'base':'src:Idle_01','kind':'expression',
            'source_clip':'00','source_duration':0,'duration':2/30,'repeat':True,'one_shot':False}]
    return write_bundle(root,source or SOURCE,geometry,clips,['Idle_01','00'])
