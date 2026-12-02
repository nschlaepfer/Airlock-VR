# Original glove asset authoring, MIT, 2026. No imported mesh or anatomy dataset.
# Run in a fresh isolated Blender background process, never a user's live file.
import bpy, bmesh, math, json, os, sys, hashlib
from mathutils import Vector, Matrix
from pathlib import Path
from pxr import Usd, UsdGeom, UsdSkel, UsdShade, UsdUtils, Sdf, Gf
ASSET=Path(__file__).resolve().parent
EVIDENCE=Path(os.environ['GLOVE_MESH_EVIDENCE'])
EVIDENCE.mkdir(parents=True,exist_ok=True)
BASE=ASSET/'black-glove-basecolor-v1.png'
ROUGH=ASSET/'black-glove-roughness-v1.png'
assert BASE.exists() and ROUGH.exists()
bpy.context.preferences.filepaths.save_version=0

def enum(obj,name,preferred):
    values=[x.identifier for x in obj.bl_rna.properties[name].enum_items]
    chosen=next((x for x in preferred if x in values),None)
    if chosen is None: raise RuntimeError((name,values))
    setattr(obj,name,chosen);return chosen

def select(*objects):
    for o in bpy.context.view_layer.objects:o.select_set(False)
    for o in objects:o.select_set(True)
    bpy.context.view_layer.objects.active=objects[0]

def objmesh(name,verts,faces,scene):
    m=bpy.data.meshes.new(name+'Surface');m.from_pydata(verts,[],faces);m.update()
    o=bpy.data.objects.new(name,m);scene.collection.objects.link(o);return o

def loft(name,points,radii,scene,radial=20):
    # Continuous rounded solid; construction solids are merged into ONE glove.
    verts=[];faces=[]
    points=[Vector(p) for p in points]
    for i,p in enumerate(points):
        direction=(points[min(i+1,len(points)-1)]-points[max(i-1,0)]).normalized()
        across=direction.cross(Vector((0,0,1))).normalized()
        normal=across.cross(direction).normalized()
        rx,rz=radii[i]
        for j in range(radial):
            a=2*math.pi*j/radial;verts.append(tuple(p+across*(rx*math.cos(a))+normal*(rz*math.sin(a))))
        if i:
            for j in range(radial):faces.append(((i-1)*radial+j,(i-1)*radial+(j+1)%radial,i*radial+(j+1)%radial,i*radial+j))
    faces.append(tuple(reversed(range(radial))));faces.append(tuple((len(points)-1)*radial+j for j in range(radial)))
    return objmesh(name,verts,faces,scene)

# RIGHT: fingers +Y; index +X, little -X; inward palm +Z. Metres.
DIGITS={
 'thumb': [('thumbKnuckle',(.024,.006,.003)),('thumbIntermediateBase',(.047,.025,.003)),('thumbIntermediateTip',(.066,.043,.004)),('thumbTip',(.084,.056,.005))],
 'index': [('indexFingerMetacarpal',(.014,.018,0)),('indexFingerKnuckle',(.025,.075,0)),('indexFingerIntermediateBase',(.031,.110,.001)),('indexFingerIntermediateTip',(.035,.134,.001)),('indexFingerTip',(.037,.154,.001))],
 'middle': [('middleFingerMetacarpal',(.001,.019,0)),('middleFingerKnuckle',(.001,.079,0)),('middleFingerIntermediateBase',(.000,.122,.001)),('middleFingerIntermediateTip',(-.001,.147,.001)),('middleFingerTip',(-.002,.168,.001))],
 'ring': [('ringFingerMetacarpal',(-.012,.017,0)),('ringFingerKnuckle',(-.022,.075,0)),('ringFingerIntermediateBase',(-.028,.112,.001)),('ringFingerIntermediateTip',(-.032,.136,.001)),('ringFingerTip',(-.035,.156,.001))],
 'little': [('littleFingerMetacarpal',(-.023,.013,0)),('littleFingerKnuckle',(-.041,.065,0)),('littleFingerIntermediateBase',(-.048,.094,.001)),('littleFingerIntermediateTip',(-.053,.113,.001)),('littleFingerTip',(-.057,.130,.001))],
}
NAMES=['wrist']+[n for points in DIGITS.values() for n,p in points]
POS={'wrist':Vector((0,0,0)),**{n:Vector(p) for points in DIGITS.values() for n,p in points}}
PARENT={'wrist':None};CHILD={'wrist':'middleFingerKnuckle'}
for points in DIGITS.values():
    prev='wrist'
    for i,(name,p) in enumerate(points):PARENT[name]=prev;CHILD[name]=points[i+1][0] if i+1<len(points) else None;prev=name

scene=bpy.data.scenes.new('Startup Glove Right Authoring')
bpy.context.window.scene=scene
scene.unit_settings.system='METRIC';scene.unit_settings.scale_length=1.0
# Cuff, heel and palm are one loft. Radius changes add a soft rolled cuff lip.
y=[-.037,-.034,-.030,-.024,-.014,0,.018,.036,.055,.068,.079,.086]
rx=[.023,.027,.029,.027,.026,.027,.033,.043,.047,.044,.031,.010]
rz=[.010,.013,.014,.012,.013,.014,.017,.019,.018,.015,.011,.004]
def spline(values,steps=5):
    out=[]
    for i in range(len(values)-1):
        p0,p1,p2,p3=values[max(0,i-1)],values[i],values[i+1],values[min(len(values)-1,i+2)]
        for k in range(steps):
            t=k/steps;out.append(.5*(2*p1+(-p0+p2)*t+(2*p0-5*p1+4*p2-p3)*t*t+(-p0+3*p1-3*p2+p3)*t*t*t))
    return out+[values[-1]]
sy,sx,sz=spline(y),spline(rx),spline(rz)
parts=[loft('PalmAndCuff',[(-.004*max(0,min(1,(a-.012)/.032)),a,-.001) for a in sy],list(zip(sx,sz)),scene,32)]
# Parametric multi-ring fingers with varying radii, blended later at the web.
widths={'thumb':.013,'index':.0105,'middle':.011,'ring':.0105,'little':.009}
for digit,records in DIGITS.items():
    chain=[Vector(p) for n,p in (records if digit=='thumb' else records[1:])]
    direction=(chain[1]-chain[0]).normalized()
    start=chain[0]-direction*(.015 if digit!='thumb' else .007)
    controls=[start]+chain+[chain[-1]+(chain[-1]-chain[-2]).normalized()*.004]
    centers=[];radii=[]
    lengths=[(controls[i+1]-controls[i]).length for i in range(len(controls)-1)]
    total=sum(lengths);traversed=0
    for segment in range(len(controls)-1):
        for j in range(8):
            t=j/8;a=controls[segment];b=controls[segment+1]
            centers.append(tuple(a.lerp(b,t)))
            distance=traversed+t*lengths[segment];fraction=distance/total
            factor=1-.25*fraction
            # Gentle anatomical joint fullness, not separate segmented solids.
            factor+=.055*math.exp(-((fraction-.40)/.10)**2)+.035*math.exp(-((fraction-.70)/.08)**2)
            remaining=total-distance;cap=widths[digit]*.80
            if remaining<cap:factor*=math.sqrt(max(.005,1-(1-remaining/cap)**2))
            radii.append((widths[digit]*factor,widths[digit]*factor*.86))
        traversed+=lengths[segment]
    centers.append(tuple(controls[-1]));radii.append((.0006,.0006))
    parts.append(loft(digit.title()+'Construction',centers,radii,scene,20))
# Thumb pad closes the thenar web continuously into the palm body.
bpy.ops.mesh.primitive_uv_sphere_add(segments=24,ring_count=16,location=(.027,.025,0))
thenar=bpy.context.object;thenar.name='ThenarConstruction';thenar.scale=(.021,.030,.016)
# Factory context creates inside current scene; apply its local scale before union.
select(thenar);bpy.ops.object.transform_apply(location=False,rotation=False,scale=True);parts.append(thenar)
select(*parts);bpy.ops.object.join();right=bpy.context.object;right.name='StartupGloveRightMesh'
remesh=right.modifiers.new('Connected sculpt surface','REMESH');enum(remesh,'mode',['VOXEL']);remesh.voxel_size=.00135;remesh.use_smooth_shade=True
select(right);bpy.ops.object.modifier_apply(modifier=remesh.name)
smooth=right.modifiers.new('Soft web and fingertip finish','SMOOTH');smooth.factor=.50;smooth.iterations=4;bpy.ops.object.modifier_apply(modifier=smooth.name)
dec=right.modifiers.new('Runtime surface budget','DECIMATE');dec.ratio=.40;bpy.ops.object.modifier_apply(modifier=dec.name)
for poly in right.data.polygons:poly.use_smooth=True
# Intentionally authored metric box UV projection: approximately 6cm per tile,
# deterministic face-local charts, isotropic fine grain; no runtime triplanar shader.
uv=right.data.uv_layers.new(name='st')
for poly in right.data.polygons:
    axis=max(range(3),key=lambda i:abs(poly.normal[i]))
    indices=(0,1) if axis==2 else (1,2) if axis==0 else (0,2)
    for li in poly.loop_indices:
        v=right.data.vertices[right.data.loops[li].vertex_index].co
        uv.data[li].uv=(v[indices[0]]/.060,v[indices[1]]/.060)

mat=bpy.data.materials.new('Original black glove satin');mat.use_nodes=True
nodes=mat.node_tree.nodes;bsdf=next(n for n in nodes if n.type=='BSDF_PRINCIPLED')
tex=nodes.new('ShaderNodeTexImage');tex.label='AI authored local base colour';tex.image=bpy.data.images.load(str(BASE));tex.image.colorspace_settings.name='sRGB'
mat.node_tree.links.new(tex.outputs['Color'],bsdf.inputs['Base Color'])
rough=nodes.new('ShaderNodeTexImage');rough.label='AI authored local roughness';rough.image=bpy.data.images.load(str(ROUGH));rough.image.colorspace_settings.name='Non-Color'
scale=nodes.new('ShaderNodeMath');enum(scale,'operation',['MULTIPLY']);scale.inputs[1].default_value=.72
mat.node_tree.links.new(rough.outputs['Color'],scale.inputs[0]);mat.node_tree.links.new(scale.outputs[0],bsdf.inputs['Roughness'])
bsdf.inputs['Roughness'].default_value=.32
if 'Coat Weight' in bsdf.inputs:bsdf.inputs['Coat Weight'].default_value=.14
if 'Coat Roughness' in bsdf.inputs:bsdf.inputs['Coat Roughness'].default_value=.24
right.data.materials.append(mat)

def segment(p,a,b):
    d=b-a;t=max(0,min(1,(p-a).dot(d)/max(d.length_squared,1e-12)));return (p-(a+d*t)).length,t

def smoothstep(t):t=max(0,min(1,t));return t*t*(3-2*t)

def rig(mesh,hand,scene):
    mirror=-1 if hand=='left' else 1
    points={n:Vector((p.x*mirror,p.y,p.z)) for n,p in POS.items()}
    arm=bpy.data.armatures.new('StartupGlove'+hand.title()+'RigData');root=bpy.data.objects.new('StartupGlove'+hand.title()+'Rig',arm);scene.collection.objects.link(root)
    select(root);bpy.ops.object.mode_set(mode='EDIT')
    for name in NAMES:
        b=arm.edit_bones.new(name);b.head=points[name]
        if name=='wrist':b.tail=Vector((0,.027,0))
        elif CHILD[name]:b.tail=points[CHILD[name]]
        else:b.tail=b.head+(b.head-points[PARENT[name]]).normalized()*.007
        if PARENT[name]:b.parent=arm.edit_bones[PARENT[name]]
        b.use_connect=False
    bpy.ops.object.mode_set(mode='OBJECT')
    mesh.parent=root
    groups={name:mesh.vertex_groups.new(name=name) for name in NAMES}
    all_weights=[]
    for vertex in mesh.data.vertices:
        p=Vector((vertex.co.x*mirror,vertex.co.y,vertex.co.z))
        choice=None
        for digit,records in DIGITS.items():
            chain=records if digit=='thumb' else records[1:]
            for i in range(len(chain)-1):
                n,a=chain[i];nextname,b=chain[i+1];distance,t=segment(p,Vector(a),Vector(b))
                if choice is None or distance<choice[0]:choice=(distance,digit,n,nextname,t)
        distance,digit,n,nextname,t=choice
        base=Vector((DIGITS[digit] if digit=='thumb' else DIGITS[digit][1:])[0][1])
        influence=smoothstep((p.x-.025)/.023) if digit=='thumb' else smoothstep((p.y-base.y+.013)/.030)
        # Palm and webs retain a broad wrist foundation; articulated portions
        # blend neighbouring semantic joints with bounded two-bone influence.
        weights={'wrist':1-influence,n:influence*(1-t),nextname:influence*t}
        weights={k:v for k,v in weights.items() if v>1e-7};total=sum(weights.values())
        all_weights.append({k:v/total for k,v in weights.items()})
    # Smooth influences over actual connected surface edges so the web does not
    # jump between unrelated finger rigs when adjacent digits bend differently.
    neighbours=[[] for v in mesh.data.vertices]
    for edge in mesh.data.edges:
        a,b=edge.vertices;neighbours[a].append(b);neighbours[b].append(a)
    for iteration in range(10):
        filtered=[]
        for i,weights in enumerate(all_weights):
            combined={k:v*.40 for k,v in weights.items()}
            near=neighbours[i]
            for j in near:
                for k,v in all_weights[j].items():combined[k]=combined.get(k,0)+v*.60/len(near)
            largest=sorted(combined.items(),key=lambda item:item[1],reverse=True)[:4]
            total=sum(v for k,v in largest);filtered.append({k:v/total for k,v in largest if v>1e-7})
        all_weights=filtered
    for i,weights in enumerate(all_weights):
        total=sum(weights.values())
        for k,v in weights.items():groups[k].add([i],v/total,'REPLACE')
    modifier=mesh.modifiers.new('ARKit semantic skin','ARMATURE');modifier.object=root;modifier.use_vertex_groups=True
    return root,points

right_rig,right_points=rig(right,'right',scene)
left_scene=bpy.data.scenes.new('Startup Glove Left Authoring');left_scene.unit_settings.system='METRIC';left_scene.unit_settings.scale_length=1
left=right.copy();left.data=right.data.copy();left.name='StartupGloveLeftMesh';left.parent=None
left.modifiers.clear();left.vertex_groups.clear();left_scene.collection.objects.link(left)
for v in left.data.vertices:v.co.x=-v.co.x
bm=bmesh.new();bm.from_mesh(left.data);bmesh.ops.reverse_faces(bm,faces=list(bm.faces));bm.to_mesh(left.data);bm.free();left.data.update()
bpy.context.window.scene=left_scene
left_rig,left_points=rig(left,'left',left_scene)

# Material-only QA studio. World up is our explicit Y convention, independent
# of Blender viewport defaults; cameras use look-at orientation.
def camera_light(scene,mesh,label):
    cam_data=bpy.data.cameras.new(label+'Camera');cam=bpy.data.objects.new(label+'Camera',cam_data);scene.collection.objects.link(cam)
    cam.location=(.18,.115,.38);target=Vector((.010,.067,0));view_z=(cam.location-target).normalized();view_x=Vector((0,1,0)).cross(view_z).normalized();view_y=view_z.cross(view_x);cam.rotation_euler=Matrix((view_x,view_y,view_z)).transposed().to_euler();cam_data.type='ORTHO';cam_data.ortho_scale=.250;scene.camera=cam
    for name,pos,power,size in [('Key',(-.15,.26,.32),2.0,.21),('Fill',(.27,.08,.15),.9,.18),('Rim',(-.17,.04,-.21),1.6,.16)]:
        ld=bpy.data.lights.new(label+name,'AREA');light=bpy.data.objects.new(label+name,ld);scene.collection.objects.link(light);light.location=pos;light.rotation_euler=(target-light.location).to_track_quat('-Z','Y').to_euler();ld.energy=power;ld.shape='DISK';ld.size=size
    world=bpy.data.worlds.new(label+'World');world.use_nodes=True;bg=next(n for n in world.node_tree.nodes if n.type=='BACKGROUND');bg.inputs['Color'].default_value=(.10,.11,.13,1);bg.inputs['Strength'].default_value=.35;scene.world=world
    try:scene.render.engine='BLENDER_EEVEE'
    except TypeError:scene.render.engine='CYCLES'
    scene.render.resolution_x=1100;scene.render.resolution_y=1100;scene.render.resolution_percentage=100
    scene.render.image_settings.file_format='PNG';scene.render.film_transparent=False
    try:scene.view_settings.view_transform='AgX'
    except TypeError:pass
    return cam
for sc,mesh,label in [(scene,right,'Right'),(left_scene,left,'Left')]:camera_light(sc,mesh,label)

# Export pre-pose skin and inspect the actual USD, rather than assuming exporter
# ordering/orientation. Blender's world metadata is changed to the documented
# authored Y-up convention while point coordinates are kept exactly unchanged.
validation={};manifest={'schema':1,'units':'meters','upAxis':'Y','bindConvention':'right: index+X little-X fingers+Y inward palm+Z; left reflectedX','jointCount':25,'hands':{}}
for hand,sc,mesh,arm,points in [('right',scene,right,right_rig,right_points),('left',left_scene,left,left_rig,left_points)]:
    bpy.context.window.scene=sc;select(mesh,arm)
    work=EVIDENCE/'exports'/hand;work.mkdir(parents=True,exist_ok=True)
    usda=work/('StartupGlove'+hand.title()+'.usda')
    bpy.ops.wm.usd_export(filepath=str(usda),selected_objects_only=True,export_animation=False,export_lights=False,export_cameras=False,convert_world_material=False,export_armatures=True,only_deform_bones=True,export_materials=True,export_uvmaps=True,export_normals=True,export_textures_mode='NEW',relative_paths=True,generate_preview_surface=True,generate_materialx_network=False,convert_orientation=False,meters_per_unit=1.0,convert_scene_units='METERS',root_prim_path='/StartupGlove'+hand.title())
    stage=Usd.Stage.Open(str(usda));UsdGeom.SetStageUpAxis(stage,UsdGeom.Tokens.y);UsdGeom.SetStageMetersPerUnit(stage,1.0)
    for prim in stage.Traverse():
        if prim.IsA(UsdShade.Shader):
            shader=UsdShade.Shader(prim);file=shader.GetInput('file')
            if file and 'roughness' in str(file.Get()):shader.CreateInput('scale',Sdf.ValueTypeNames.Float4).Set(Gf.Vec4f(.72,.72,.72,.72))
    skeletons=[UsdSkel.Skeleton(p) for p in stage.Traverse() if p.IsA(UsdSkel.Skeleton)];assert len(skeletons)==1
    skel=skeletons[0];joints=list(skel.GetJointsAttr().Get());parents=list(UsdSkel.Topology(joints).GetParentIndices());bind=list(skel.GetBindTransformsAttr().Get());semantics=[str(j).split('/')[-1] for j in joints];assert set(semantics)==set(NAMES)
    stage.GetRootLayer().Save();usdc=work/('StartupGlove'+hand.title()+'.usdc');stage.Export(str(usdc), addSourceFileComment=False)
    final=ASSET/('StartupGlove'+hand.title()+'.usdz');assert UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(usdc)),str(final))
    # Native column-vector matrices are the transpose of Gf row-vector matrices;
    # flattening Gf rows yields column-major native storage of that transpose.
    native_matrices=[[float(m[r][c]) for r in range(4) for c in range(4)] for m in bind]
    bm=bmesh.new();bm.from_mesh(mesh.data);bm.verts.ensure_lookup_table()
    unseen=set(bm.verts);components=0
    while unseen:
        components+=1;stack=[unseen.pop()]
        while stack:
            v=stack.pop()
            for edge in v.link_edges:
                o=edge.other_vert(v)
                if o in unseen:unseen.remove(o);stack.append(o)
    weights=[sum(g.weight for g in v.groups) for v in mesh.data.vertices]
    report={'vertices':len(bm.verts),'edges':len(bm.edges),'faces':len(bm.faces),'triangles':sum(len(f.verts)-2 for f in bm.faces),'connectedComponents':components,'nonManifoldEdges':sum(not e.is_manifold for e in bm.edges),'boundaryEdges':sum(e.is_boundary for e in bm.edges),'looseVertices':sum(not v.link_edges for v in bm.verts),'signedVolumeM3':bm.calc_volume(signed=True),'bones':len(arm.data.bones),'weightMaxInfluences':max(len(v.groups) for v in mesh.data.vertices),'weightMinSum':min(weights),'weightMaxSum':max(weights),'uvLoops':len(mesh.data.uv_layers.active.data),'dimensionsMetres':list(mesh.dimensions),'modelTransform':[[float(v) for v in row] for row in mesh.matrix_world],'rigTransform':[[float(v) for v in row] for row in arm.matrix_world],'usdJointCount':len(joints),'usdzBytes':final.stat().st_size}
    assert components==1 and report['nonManifoldEdges']==0 and report['looseVertices']==0 and report['boundaryEdges']==0 and report['signedVolumeM3']>0
    assert max(abs(w-1) for w in weights)<1e-5 and report['weightMaxInfluences']<=4
    bm.free();validation[hand]=report
    meshpaths=[str(p.GetPath()) for p in stage.Traverse() if p.IsA(UsdGeom.Mesh)]
    manifest['hands'][hand]={'asset':final.name,'skeletonPath':str(skel.GetPath()),'meshPaths':meshpaths,'jointNames':[str(j) for j in joints],'semanticNames':semantics,'parentIndices':parents,'globalBindTransforms':native_matrices,'canonicalPositions':[[float(v) for v in points[n]] for n in semantics],'directionChild':[semantics.index(CHILD[n]) if CHILD[n] else -1 for n in semantics],'leafDirectionParent':[semantics.index(PARENT[n]) if not CHILD[n] and PARENT[n] else -1 for n in semantics],'inwardPalmNormal':[0,0,1],'rootPositionSemantic':'wrist','rootDirectionSemantic':'middleFingerKnuckle','modelTransform':[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1]}
(ASSET/'startup-glove-rig-v1.json').write_text(json.dumps(manifest,indent=2)+'\n')
(EVIDENCE/'mesh-validation.json').write_text(json.dumps(validation,indent=2)+'\n')

# Keep authoring file unposed, both hand scenes available. Pack images so editable
# blend is portable without duplicating a user scene or fetching external files.
bpy.context.window.scene=scene
bpy.ops.file.pack_all()
for image, path in ((tex.image, BASE), (rough.image, ROUGH)):
    image.filepath = '//' + path.name
bpy.ops.wm.save_as_mainfile(filepath=str(ASSET/'StartupGloves.blend'))
# Render right open in two lighting intensities, and one curled pose plus left.
for hand,sc,arm in [('right',scene,right_rig),('left',left_scene,left_rig)]:
    bpy.context.window.scene=sc
    sc.render.filepath=str(EVIDENCE/(hand+'-open-neutral.png'));bpy.ops.render.render(write_still=True)
    if hand=='right':
        lights=[o for o in sc.objects if o.type=='LIGHT']
        for o in lights:o.data.energy*=2.8
        sc.render.filepath=str(EVIDENCE/'right-open-bright.png');bpy.ops.render.render(write_still=True)
        for o in lights:o.data.energy/=2.8
        for digit,records in DIGITS.items():
            if digit=='thumb':continue
            for name,angle in [(records[1][0],.85),(records[2][0],1.10),(records[3][0],.65)]:
                pose=arm.pose.bones[name];pose.rotation_mode='XYZ';pose.rotation_euler.x=angle
        sc.render.filepath=str(EVIDENCE/'right-curled-neutral.png');bpy.ops.render.render(write_still=True)
print('GLOVE_ASSET_RESULT',json.dumps(validation))
