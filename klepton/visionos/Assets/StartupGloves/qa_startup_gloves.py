# Mac-only visual and deformation QA, isolated Blender file/process.
import bpy,json,os,math,shutil
from pathlib import Path
from mathutils import Vector,Matrix
ASSET=Path(__file__).resolve().parent;OUT=Path(os.environ['GLOVE_MESH_EVIDENCE']);DRAFT=OUT/'draft-v4';DRAFT.mkdir(exist_ok=True)
for name in ['right-open-neutral.png','right-open-bright.png','right-curled-neutral.png','left-open-neutral.png']:
    src=OUT/name
    if src.exists() and not (DRAFT/name).exists():shutil.copyfile(src,DRAFT/name)
bpy.ops.wm.open_mainfile(filepath=str(ASSET/'StartupGloves.blend'))
reports={}
def pose(hand,name):
    sc=bpy.data.scenes['Startup Glove '+hand.title()+' Authoring'];bpy.context.window.scene=sc
    arm=bpy.data.objects['StartupGlove'+hand.title()+'Rig'];mesh=bpy.data.objects['StartupGlove'+hand.title()+'Mesh']
    for b in arm.pose.bones:b.rotation_mode='XYZ';b.rotation_euler=(0,0,0)
    digits=['index','middle','ring','little'] if name=='fist' else ['middle','ring','little']
    for d in digits:
        for suffix,angle in [('Knuckle',1.15),('IntermediateBase',1.35),('IntermediateTip',.65)]:arm.pose.bones[d+'Finger'+suffix].rotation_euler.x=angle
    if name=='fist':
        sign=1 if hand=='right' else -1
        for joint,angles in [('thumbKnuckle',(.25,0,.45)),('thumbIntermediateBase',(.6,0,.50)),('thumbIntermediateTip',(.45,0,.3))]:
            arm.pose.bones[joint].rotation_euler=(angles[0],angles[1],angles[2]*sign)
    elif name=='trigger-curl':
        for suffix,angle in [('Knuckle',.12),('IntermediateBase',1.05),('IntermediateTip',.50)]:arm.pose.bones['indexFinger'+suffix].rotation_euler.x=angle
    bpy.context.view_layer.update()
    evaluated=mesh.evaluated_get(bpy.context.evaluated_depsgraph_get());surface=evaluated.to_mesh()
    assert len(surface.vertices)==len(mesh.data.vertices)
    displacements=[(v.co-mesh.data.vertices[i].co).length for i,v in enumerate(surface.vertices)]
    assert all(math.isfinite(x) for x in displacements) and max(displacements)<.20
    finite=all(all(math.isfinite(float(x)) for x in v.co) for v in surface.vertices)
    reports[hand+'-'+name]={'vertices':len(surface.vertices),'maxDisplacementMetres':max(displacements),'finiteVertices':finite,'topologyUnchanged':len(surface.polygons)==len(mesh.data.polygons),'visualSelfContactReviewRequired':True}
    evaluated.to_mesh_clear()
    sc.render.filepath=str(OUT/(hand+'-'+name+'-neutral.png'));bpy.ops.render.render(write_still=True)
    return sc
for h,n in [('right','fist'),('left','fist'),('right','trigger-ready'),('right','trigger-curl')]:pose(h,n)
sc=pose('right','fist');cam=sc.camera;original=cam.matrix_world.copy();cam.location=(.34,.12,.17)
target=Vector((.01,.06,.02));z=(cam.location-target).normalized();x=Vector((0,1,0)).cross(z).normalized();y=z.cross(x);cam.rotation_euler=Matrix((x,y,z)).transposed().to_euler();sc.render.filepath=str(OUT/'right-fist-side.png');bpy.ops.render.render(write_still=True);cam.matrix_world=original
(OUT/'pose-validation.json').write_text(json.dumps(reports,indent=2)+'\n')
print('POSE_GLOVE_VALIDATION',json.dumps(reports))
