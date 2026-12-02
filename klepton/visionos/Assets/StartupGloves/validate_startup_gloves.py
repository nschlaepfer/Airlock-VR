# Original local asset validation. Run with Blender's bundled pxr; no scene writes.
import json,zipfile,math,hashlib,os
from pathlib import Path
from pxr import Usd,UsdGeom,UsdSkel,UsdShade,Ar,Gf
ASSET=Path(__file__).resolve().parent
OUT=Path(os.environ['GLOVE_MESH_EVIDENCE'])
rig=json.loads((ASSET/'startup-glove-rig-v1.json').read_text())
assert rig['schema']==1 and rig['units']=='meters' and rig['upAxis']=='Y'
results={}
for hand,desc in rig['hands'].items():
    path=ASSET/desc['asset'];stage=Usd.Stage.Open(str(path));assert stage
    assert UsdGeom.GetStageUpAxis(stage)=='Y' and UsdGeom.GetStageMetersPerUnit(stage)==1
    skel=UsdSkel.Skeleton(stage.GetPrimAtPath(desc['skeletonPath']));assert skel
    names=list(skel.GetJointsAttr().Get());bind=list(skel.GetBindTransformsAttr().Get());rest=list(skel.GetRestTransformsAttr().Get())
    assert [str(n) for n in names]==desc['jointNames']
    parents=list(UsdSkel.Topology(names).GetParentIndices());assert parents==desc['parentIndices']
    globals=[];matrix_error=0;translation_error=0
    for i,m in enumerate(rest):
        g=m if parents[i]<0 else m*globals[parents[i]];globals.append(g)
        matrix_error=max(matrix_error,max(abs(g[r][c]-bind[i][r][c]) for r in range(4) for c in range(4)))
        translation_error=max(translation_error,(bind[i].ExtractTranslation()-Gf.Vec3d(*desc['canonicalPositions'][i])).GetLength())
        assert max(abs(bind[i][r][c]-desc['globalBindTransforms'][i][r*4+c]) for r in range(4) for c in range(4))<1e-7
    assert matrix_error<1e-5 and translation_error<1e-6
    assert len(names)==25 and len(set(desc['semanticNames']))==25
    meshreports=[];world=UsdGeom.XformCache()
    for mp in desc['meshPaths']:
        prim=stage.GetPrimAtPath(mp);mesh=UsdGeom.Mesh(prim);binding=UsdSkel.BindingAPI(prim)
        transform=world.GetLocalToWorldTransform(prim)
        assert max(abs(transform[r][c]-(1 if r==c else 0)) for r in range(4) for c in range(4))<1e-7
        assert binding.GetSkeletonRel().GetTargets()==[skel.GetPath()]
        points=mesh.GetPointsAttr().Get();weights=binding.GetJointWeightsPrimvar().Get();indices=binding.GetJointIndicesPrimvar().Get();n=binding.GetJointWeightsPrimvar().GetElementSize()
        assert 1<=n<=4 and len(weights)==len(indices)==len(points)*n
        assert all(math.isfinite(float(w)) and 0<=w<=1 for w in weights)
        assert all(0<=i<25 for i in indices)
        assert all(abs(sum(weights[i*n:(i+1)*n])-1)<1e-5 for i in range(len(points)))
        assert all(all(math.isfinite(float(x)) for x in p) for p in points)
        uv=UsdGeom.PrimvarsAPI(prim).GetPrimvar('st');assert uv and len(uv.Get())>0
        meshreports.append({'vertices':len(points),'influences':n,'uvCount':len(uv.Get()),'identityModelTransform':True})
    textures=[]
    with zipfile.ZipFile(path) as archive:
        members=set(archive.namelist())
        for info in archive.infolist():
            assert info.compress_type==zipfile.ZIP_STORED
            with path.open('rb') as f:
                f.seek(info.header_offset+26);import struct;nl,xl=struct.unpack('<HH',f.read(4))
            assert (info.header_offset+30+nl+xl)%64==0
        for prim in stage.Traverse():
            assert not prim.IsA(UsdGeom.Camera)
            if prim.IsA(UsdShade.Shader):
                shader=UsdShade.Shader(prim);file=shader.GetInput('file')
                if not file:continue
                value=file.Get();asset=str(value.path);assert asset in members,(asset,members)
                raw=archive.read(asset);source=ASSET/Path(asset).name
                assert source.exists() and hashlib.sha256(raw).digest()==hashlib.sha256(source.read_bytes()).digest()
                textures.append({'path':asset,'sha256':hashlib.sha256(raw).hexdigest(),'colorSpace':shader.GetInput('sourceColorSpace').Get()})
                if 'roughness' in asset:
                    assert shader.GetInput('sourceColorSpace').Get()=='raw'
                    assert abs(shader.GetInput('scale').Get()[0]-.72)<1e-6
    assert len(textures)==2
    results[hand]={'joints':25,'bindRestMatrixMaxError':matrix_error,'canonicalTranslationMaxErrorMetres':translation_error,'meshes':meshreports,'textures':textures,'usdzUncompressedAligned':True,'sha256':hashlib.sha256(path.read_bytes()).hexdigest()}
# Reflection is baked into vertices/binds, not a negative runtime scale.
a=rig['hands']['right'];b=rig['hands']['left']
assert a['semanticNames']==b['semanticNames']
for r,l in zip(a['canonicalPositions'],b['canonicalPositions']):assert max(abs(r[0]+l[0]),abs(r[1]-l[1]),abs(r[2]-l[2]))<1e-8
(OUT/'usd-validation.json').write_text(json.dumps(results,indent=2)+'\n')
print('USD_GLOVE_VALIDATION',json.dumps(results))
