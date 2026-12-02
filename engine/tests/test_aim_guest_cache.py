"""Guest cache identity checks. Translation/signing are explicit fixture stubs."""
import importlib.util,json,os,plistlib,shutil,tempfile,unittest
from pathlib import Path

class GuestCacheTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup);self.base=Path(self.temp.name)
        src=Path(os.environ.get("GUEST_BUILD_MODULE",str(Path(__file__).resolve().parents[1]/"gb/build.py")))
        spec=importlib.util.spec_from_file_location("guest_cache_test_build",src);self.m=importlib.util.module_from_spec(spec);spec.loader.exec_module(self.m)
        self.work=self.base/"work";self.work.mkdir();self.calls=0;self.mutation=None
        self.a=self.tree("a");self.use(self.a);self.m._run=self.run_fixture
    def tree(self,name):
        root=self.base/name;k=root/"klepton";v=k/"visionos";guest=v/"build/glovebox-guest";guest.mkdir(parents=True);(k/"tools").mkdir()
        for tool in ["klepton_alyx_aim.py","klepton_ldwrap.py"]:(k/"tools"/tool).write_text("fixture")
        fw=guest/"libserver.xcframework";binary=fw/"xros-arm64/libserver.framework/libserver";binary.parent.mkdir(parents=True);binary.write_bytes(b"original-server")
        (fw/"Info.plist").write_bytes(plistlib.dumps({"AvailableLibraries":[{"LibraryIdentifier":"xros-arm64","BinaryPath":"libserver.framework/libserver","SupportedPlatform":"xros","SupportedArchitectures":["arm64"]}]}))
        (guest/"libtier0.xcframework").mkdir();(guest/"libtier0.xcframework/payload").write_bytes(b"thread-local-before")
        (guest/"libs.txt").write_text("libserver libtier0");return root
    def use(self,root):self.m.K=str(root/"klepton");self.m.V=str(root/"klepton/visionos")
    def guest(self,root):return root/"klepton/visionos/build/glovebox-guest"
    def build(self):return Path(self.m.aim_guest(str(self.work),lambda *a,**k:None))
    def run_fixture(self,args,*a,**k):
        if args[0]=="codesign":return
        self.calls+=1;source=Path(args[2]);out=Path(args[args.index("-o")+1]);out.write_bytes(b"derived-"+source.read_bytes());Path(str(out)+".aim.json").write_text(json.dumps({"output":str(out)}))
        if self.mutation:self.mutation()
    def test_same_inputs_cache_hit(self):
        one=self.build();two=self.build();self.assertEqual(one,two);self.assertEqual(self.calls,1)
    def test_same_server_different_checkout_never_uses_old_sibling(self):
        first=self.build();b=self.tree("b");self.use(b);second=self.build();self.assertNotEqual(first,second)
        self.assertEqual((second/"libtier0.xcframework").resolve(),(self.guest(b)/"libtier0.xcframework").resolve())
        (self.guest(self.a)/"libtier0.xcframework/payload").write_bytes(b"old-checkout-mutated")
        self.assertEqual((second/"libtier0.xcframework/payload").read_bytes(),b"thread-local-before")
    def test_nonserver_code_change_invalidates_key(self):
        first=self.build();(self.guest(self.a)/"libtier0.xcframework/payload").write_bytes(b"thread-local-fixed")
        second=self.build();self.assertNotEqual(first,second);self.assertEqual(self.calls,2)
        self.assertEqual((second/"libtier0.xcframework/payload").read_bytes(),b"thread-local-fixed")
    def test_guest_list_change_invalidates_key(self):
        first=self.build();(self.guest(self.a)/"libs.txt").write_text("libserver libtier0 other")
        self.assertNotEqual(first,self.build())
    def test_foreign_cache_link_refused_even_with_same_bytes(self):
        first=self.build();b=self.tree("b");link=first/"libtier0.xcframework";link.unlink();link.symlink_to((self.guest(b)/"libtier0.xcframework").resolve())
        self.assertEqual(first,self.build());self.assertEqual(self.calls,2)
        self.assertEqual(link.resolve(),(self.guest(self.a)/"libtier0.xcframework").resolve())
        self.assertEqual(len(list(first.parent.glob(first.name+".invalid-*"))),1)
    def test_nonserver_changes_during_preparation_refused(self):
        self.mutation=lambda:(self.guest(self.a)/"libtier0.xcframework/payload").write_bytes(b"changed-during-prepare")
        with self.assertRaisesRegex(self.m.StepError,"changed during"):self.build()
        self.assertEqual(list((self.work/"aim-guest-cache").iterdir()),[])
    def test_unmaterialized_directory_refused(self):
        other=self.tree("other");path=self.guest(self.a)/"libtier0.xcframework";shutil.rmtree(path);path.symlink_to(self.guest(other)/"libtier0.xcframework")
        with self.assertRaises(self.m.StepError):self.build()

if __name__=="__main__":unittest.main()
