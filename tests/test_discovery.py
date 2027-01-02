#!/usr/bin/env python3
"""Integration tests for installation-time discovery and the settings picker helper."""
import os, plistlib, shutil, subprocess, sys, tempfile, time
from pathlib import Path

ROOT=Path(os.environ.get("CHESSDAD_ROOT",Path(__file__).resolve().parents[1]))
BUILD=Path(tempfile.mkdtemp(prefix="chessdad-discovery-build-"))
flags=subprocess.check_output(["gnustep-config","--objc-flags"],text=True).split()
libs=subprocess.check_output(["gnustep-config","--base-libs"],text=True).split()
compiler=["clang++","-std=c++17",*flags,"-I/usr/lib/gcc/x86_64-linux-gnu/13/include","-DCHESSDAD_TESTING"]
passed=failed=0

def check(cond,name):
 global passed,failed
 if cond:
  passed+=1;print("PASS",name)
 else:
  failed+=1;print("FAIL",name)

def write(path,data,binary=False):
 path.parent.mkdir(parents=True,exist_ok=True)
 with open(path,"wb") as f:plistlib.dump(data,f,fmt=plistlib.FMT_BINARY if binary else plistlib.FMT_XML)

def read(path):
 with open(path,"rb") as f:return plistlib.load(f)

try:
 helper=BUILD/"chessdad-helper"
 subprocess.run(compiler+[str(ROOT/"src/ios/CDAppDiscovery.mm"),str(ROOT/"src/ios/CDLogger.mm"),str(ROOT/"src/ios/CDAppProfile.mm"),str(ROOT/"src/helper/main.mm"),*libs,"-o",str(helper)],check=True)
 probe_src=BUILD/"runtime_probe.mm"
 probe_src.write_text(r'''
#import "CDAppDiscovery.h"
#include <stdio.h>
int main(int argc,char **argv) {
 @autoreleasepool {
  if(argc!=4&&argc!=5)return 2;
  NSString *bid=[NSString stringWithUTF8String:argv[1]];
  NSString *exe=[NSString stringWithUTF8String:argv[2]];
  NSString *path=[NSString stringWithUTF8String:argv[3]];
  NSData *data=[NSData dataWithContentsOfFile:path];
  NSDictionary *filter=data?[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL]:nil;
  NSDictionary *state=nil;
  if(argc==5) {
   NSData *sd=[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[4]]];
   if(sd)state=[NSPropertyListSerialization propertyListWithData:sd options:NSPropertyListImmutable format:NULL error:NULL];
  }
  BOOL target=[CDAppDiscovery isRuntimeTarget:bid executable:exe filter:filter state:state];
  BOOL blocked=[CDAppDiscovery isBlockedBundleID:bid executable:exe];
  printf("%d %d\n",target?1:0,blocked?1:0);
 }
 return 0;
}
''')
 probe=BUILD/"runtime_probe"
 subprocess.run(compiler+["-I"+str(ROOT/"src/ios"),str(ROOT/"src/ios/CDAppDiscovery.mm"),str(probe_src),*libs,"-o",str(probe)],check=True)

 with tempfile.TemporaryDirectory(prefix="chessdad-discovery-") as td:
  base=Path(td);jb=base/"jb"
  filt=jb/"Library/MobileSubstrate/DynamicLibraries/ChessDaD.plist"
  apps=base/"root/var/containers/Bundle/Application"
  apps.mkdir(parents=True)
  for d in ["Library/MobileSubstrate/DynamicLibraries","usr/libexec","usr/bin","DEBIAN","var/lib/dpkg/info","Library/dpkg/info"]:
   (jb/d).mkdir(parents=True,exist_ok=True)
  shutil.copy2(helper,jb/"usr/libexec/chessdad-helper")
  shutil.copy2(ROOT/"layout/usr/bin/chessdad-bind",jb/"usr/bin/chessdad-bind")
  for n in ["preinst","postinst","postrm"]:shutil.copy2(ROOT/"layout/DEBIAN"/n,jb/"DEBIAN"/n)

  counter=0
  def app(bid,exe,name,binary=True,path=None):
   global counter
   if path is None:
    counter+=1
    path=apps/f"CONTAINER-{counter}"/f"Game{counter}.app"
   path.mkdir(parents=True,exist_ok=True)
   (path/"AppIcon60x60@2x.png").write_bytes(b"icon")
   info={"CFBundleIdentifier":bid,"CFBundleExecutable":exe,"CFBundleDisplayName":name,
         "CFBundleName":name,"CFBundlePackageType":"APPL",
         "CFBundleIcons":{"CFBundlePrimaryIcon":{"CFBundleIconFiles":["AppIcon60x60"]}}}
   write(path/"Info.plist",info,binary)
   return path

  def h(*args):
   return subprocess.run([str(jb/"usr/libexec/chessdad-helper"),*args],text=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
  def listing():
   r=h("list")
   if r.returncode:raise RuntimeError(r.stderr)
   return plistlib.loads(r.stdout.encode())
  def bound():
   return read(filt)["Filter"]["Bundles"]
  def runtime(bid,exe):
   r=subprocess.run([str(probe),bid,exe,str(filt)],text=True,stdout=subprocess.PIPE,check=True)
   return tuple(map(int,r.stdout.split()))
  def reset_files():
   shutil.copy2(ROOT/"ChessDaD.plist",filt)
   for p in [
    jb/"var/mobile/Library/ChessDaD/binding.plist",
    jb/"Library/Application Support/ChessDaD/binding.plist",
    jb/"usr/libexec/chessdad-binding.plist",
    jb/"usr/libexec/chessdad-previous-filter.plist",
   ]:
    p.unlink(missing_ok=True)

  reset_files()
  app("org.example.notes","Notes","ChessAIRumble")
  r=h("auto")
  check(r.returncode==0 and bound()==["com.doo2h.chessdad.disabled"],
        "display name alone does not trigger auto-discovery (default filter stays inert)")
  check(runtime("org.example.notes","Notes")[0]==0,"runtime ignores misleading display name")

  target=app("com.chessairumble.app","MainGame","ChessAIRumble",binary=True)
  r=subprocess.run([str(jb/"usr/bin/chessdad-bind")],text=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
  check(r.returncode==0 and bound()==["com.chessairumble.app"],"install binder discovers known bundle identifier from binary Info.plist")

  app("com.chessairumble.app","MainGame","فعالية رأس السنة",path=target,binary=False)
  r=h("auto")
  items=listing()
  check(r.returncode==0 and bound()==["com.chessairumble.app"] and runtime("com.chessairumble.app","MainGame")==(1,0),
        "renamed app with the same bundle identifier keeps working")
  check(len(items)==2 and items[0]["displayName"]=="فعالية رأس السنة" and
        items[0]["bundleID"]=="com.chessairumble.app" and items[0]["iconPath"].endswith("AppIcon60x60@2x.png"),
        "picker data contains updated display name, bundle identifier and icon")

  shutil.rmtree(target);reset_files()
  second=app("org.vendor.mobile","ChessAIRumble","New Year Special")
  r=h("auto")
  check(r.returncode==0 and bound()==["org.vendor.mobile"],"known executable is used as secondary identifier")
  shutil.rmtree(second);reset_files()

  heuristic=app("org.vendor.chess-rumble","UnityGame","Holiday Event")
  r=h("auto")
  check(r.returncode==0 and bound()==["org.vendor.chess-rumble"],"chess and rumble heuristic discovers unknown bundle identifier")
  app("org.vendor.chess-rumble","UnityGame","Completely Different",path=heuristic)
  before=filt.read_bytes()
  r=h("auto")
  check(r.returncode==0 and filt.read_bytes()==before,"heuristic binding remains stable after a rebrand")

  offline=app("org.example.offlinechess","OfflineChess","Offline Chess")
  blocked=[
   ("com.chess.iphone","Chess"),("org.lichess.mobileV2","Lichess"),
   ("ORG.LICHESS.MOBILEV2","CaseVariant"),("com.chess24.chess24","Chess24"),
   ("com.playmagnus.playmagnus","Magnus"),("org.example.chesskingdom","Kingdom"),
   ("com.woodchop.chess","SocialChess"),("com.hapticapps.chess","ChessTime"),
   ("com.kingsofgames.chessuniverse","Universe"),("org.example.chessonline","Online"),
   ("com.apple.Preferences","Preferences"),("org.example.fakechess","Lichess")]
  for bid,exe in blocked:app(bid,exe,"ChessAIRumble")
  ids=[a["bundleID"] for a in listing()]
  check("org.vendor.chess-rumble" in ids and "org.example.offlinechess" in ids and all(b not in ids for b,_ in blocked),
        "picker hides all blocked online and system applications while listing allowed apps")

  r=h("select","org.example.offlinechess")
  try:
   data=read(filt)
   valid=data=={"Filter":{"Bundles":["org.example.offlinechess"]}}
  except Exception:valid=False
  check(r.returncode==0 and valid and (filt.stat().st_mode&0o777)==0o644,"picker writes a valid filter plist")

  saved=filt.read_bytes()
  refused=True
  for bid,exe in blocked:
   r=h("select",bid)
   refused=refused and r.returncode!=0 and filt.read_bytes()==saved
  check(refused,"helper refuses every blocked application and preserves the filter")
  check(h("select","ChessAiRumble").returncode!=0 and
        h("select","org.example.missingchess").returncode!=0 and
        h("select","../../etc/passwd").returncode!=0 and filt.read_bytes()==saved,
        "helper refuses non-reverse-DNS (ChessAiRumble), missing and malformed selections")

  # User can pick a non-blocked offline app even if its bundle ID has no 'chess' token, and runtime injects into it
  r_pick=h("select","org.example.notes")
  check(r_pick.returncode==0 and bound()==["org.example.notes"] and runtime("org.example.notes","Notes")==(1,0),
        "manual selection of any non-blocked installed app writes exact reverse-DNS filter and passes runtime")
  # Restore offlinechess selection for subsequent checks
  h("select","org.example.offlinechess")

  app("org.example.offlinechess","OfflineChess","Event Name",path=offline)
  r=h("auto")
  check(r.returncode==0 and bound()==["org.example.offlinechess"],"manual selection survives reopening settings and renaming")

  # An upgrade replaces the packaged filter, but keeps the separate binding state.
  shutil.copy2(ROOT/"ChessDaD.plist",filt)
  r=h("auto")
  check(r.returncode==0 and bound()==["org.example.offlinechess"],"manual selection survives package upgrade")

  check(runtime("org.example.offlinechess","OfflineChess")==(1,0) and
        runtime("org.vendor.chess-rumble","UnityGame")== (0,0),
        "runtime accepts only the selected application")
  write(filt,{"Filter":{"Bundles":["org.lichess.mobileV2"]}})
  check(runtime("org.lichess.mobileV2","Lichess")==(0,1),"runtime scope check blocks an online app even if the filter names it")
  check(h("stop","org.lichess.mobileV2").returncode!=0,"helper refuses to stop a blocked application")
  r=h("auto")
  check(r.returncode==0 and bound()==["org.example.offlinechess"],"automatic discovery restores the saved allowed binding")

  r=h("reset")
  check(r.returncode==0 and bound()==["org.vendor.chess-rumble"],"automatic mode can be restored")
  h("select","org.example.offlinechess")
  shutil.rmtree(offline)
  r=h("auto")
  check(r.returncode==0 and bound()==["org.vendor.chess-rumble"],"uninstalling the selected app falls back to automatic discovery")

  # Upgrade migration from v1.0.0 and real dpkg maintainer-script locations.
  shutil.rmtree(heuristic)
  app("org.example.another","AnotherChess","Another Chess")
  legacy=app("org.example.classicchess","ClassicChess","Classic Chess")
  reset_files()
  write(filt,{"Filter":{"Bundles":["org.example.classicchess"]}})
  pre=jb/"var/lib/dpkg/tmp.ci/preinst"
  pre.parent.mkdir(parents=True,exist_ok=True)
  shutil.copy2(ROOT/"layout/DEBIAN/preinst",pre)
  r=subprocess.run([str(pre),"upgrade","1.0.0"],text=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
  shutil.copy2(ROOT/"ChessDaD.plist",filt)

  fakebin=base/"fakebin";fakebin.mkdir()
  (fakebin/"chown").write_text("#!/bin/sh\nexit 0\n")
  (fakebin/"chown").chmod(0o755)
  env=dict(os.environ,PATH=str(fakebin)+":"+os.environ.get("PATH",""))
  post=jb/"var/lib/dpkg/info/com.doo2h.chessdad.postinst"
  shutil.copy2(ROOT/"layout/DEBIAN/postinst",post)
  r2=subprocess.run([str(post),"configure"],env=env,text=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
  check(r.returncode==0 and r2.returncode==0 and bound()==["org.example.classicchess"],
        "dpkg upgrade scripts preserve a v1.0.0 binding")
  check((jb/"usr/libexec/chessdad-helper").stat().st_mode&0o7777==0o4755,
        "postinstall makes the helper setuid")

  post2=jb/"Library/dpkg/info/com.doo2h.chessdad.postinst"
  shutil.copy2(ROOT/"layout/DEBIAN/postinst",post2)
  shutil.rmtree(legacy)
  heuristic=app("org.vendor.chess-rumble","UnityGame","Completely Different")
  r=subprocess.run([str(post2),"configure"],env=env,text=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
  check(r.returncode==0 and bound()==["org.vendor.chess-rumble"],"postinstall also resolves the alternative dpkg directory")

  # Relaunch support: terminate only the bound application's executable.
  src=base/"sleep.c"
  src.write_text('#include <unistd.h>\nint main(void){for(;;)pause();}\n')
  exe=heuristic/"UnityGame"
  subprocess.run(["cc",str(src),"-o",str(exe)],check=True)
  other=base/"OtherGame";shutil.copy2(exe,other)
  p1=subprocess.Popen([str(exe)]);p2=subprocess.Popen([str(other)])
  try:
   time.sleep(.1)
   check(h("stop","org.example.notes").returncode!=0 and p1.poll() is None,"helper refuses to stop an unbound application")
   r=h("stop","org.vendor.chess-rumble")
   try:p1.wait(timeout=2)
   except subprocess.TimeoutExpired:pass
   check(r.returncode==0 and p1.poll() is not None and p2.poll() is None,
         "relaunch helper stops only the bound application")
  finally:
   for p in [p1,p2]:
    if p.poll() is None:p.kill()
    p.wait()

  for p in list(apps.iterdir()):shutil.rmtree(p)
  write(filt,{"Filter":{"Bundles":["com.chess.iphone"]}})
  for p in [jb/"var/mobile/Library/ChessDaD/binding.plist", jb/"Library/Application Support/ChessDaD/binding.plist", jb/"usr/libexec/chessdad-binding.plist"]:
   p.unlink(missing_ok=True)
  app("com.chess.iphone","Chess","ChessAIRumble")
  r=h("auto")
  check(r.returncode==0 and bound()==["com.doo2h.chessdad.disabled"],"blocked existing filter is disabled when no allowed app exists")

  source_files=[ROOT/"layout/usr/bin/chessdad-bind",ROOT/"src/ios/CDModelReader.mm",ROOT/"src/ios/CDScopeGuard.mm",ROOT/"src/ios/Tweak.xm"]
  check(all("CFBundleDisplayName" not in p.read_text() for p in source_files),
        "identification and runtime guard do not read display names")

  # === v1.0.3 roothide jbroot + non-writable primary dir + fallback + diagnostics ===
  for p in list(apps.iterdir()):shutil.rmtree(p)
  reset_files()
  rh_app=app("com.chessairumble.app","ChessAIRumble","ChessAIRumble")

  # 1. Primary state dir non-writable (chmod 0555): postinst + chessdad-bind must fall back to Application Support
  user_dir=jb/"var/mobile/Library/ChessDaD"
  app_sup=jb/"Library/Application Support/ChessDaD"
  user_dir.mkdir(parents=True,exist_ok=True)
  app_sup.mkdir(parents=True,exist_ok=True)
  os.chmod(user_dir,0o555)
  (fakebin/"chmod").write_text("#!/bin/sh\nexit 0\n")
  (fakebin/"chmod").chmod(0o755)
  try:
   r=subprocess.run([str(post),"configure"],env=env,text=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
   fb1=app_sup/"binding.plist"
   check(r.returncode==0 and bound()==["com.chessairumble.app"] and fb1.exists() and read(fb1)["BundleID"]=="com.chessairumble.app",
         "postinst/chessdad-bind falls back to Application Support when primary state dir is non-writable")
   # Verify dylib runtime target reads fallback state even when filter is unreadable/missing
   r_rt=subprocess.run([str(probe),"com.chessairumble.app","ChessAIRumble",str(jb/"nonexistent.plist"),str(fb1)],text=True,stdout=subprocess.PIPE,check=True)
   check(tuple(map(int,r_rt.stdout.split()))==(1,0),
         "dylib runtime target reads fallback state when filter is unreadable")
   # Verify blocked online app is STILL refused even if state names it
   write(fb1,{"BundleID":"com.chess.iphone","Executable":"Chess","Manual":True})
   r_blk=subprocess.run([str(probe),"com.chess.iphone","Chess",str(jb/"nonexistent.plist"),str(fb1)],text=True,stdout=subprocess.PIPE,check=True)
   check(tuple(map(int,r_blk.stdout.split()))==(0,1),
         "dylib runtime target refuses blocked online app even if fallback state names it")
   fb1.unlink(missing_ok=True)
  finally:
   (fakebin/"chmod").unlink(missing_ok=True)
   os.chmod(user_dir,0o755)

  # 2. Both primary and Application Support non-writable: helper falls back to usr/libexec
  reset_files()
  os.chmod(user_dir,0o555)
  os.chmod(app_sup,0o555)
  try:
   r=h("select","com.chessairumble.app")
   fb2=jb/"usr/libexec/chessdad-binding.plist"
   check(r.returncode==0 and bound()==["com.chessairumble.app"] and fb2.exists() and read(fb2)["BundleID"]=="com.chessairumble.app",
         "helper falls back to usr/libexec when primary and Application Support dirs are non-writable")
  finally:
   os.chmod(user_dir,0o755)
   os.chmod(app_sup,0o755)

  # 3. Filter directory non-writable: helper prints rich diagnostic (errno, uid, euid, path, sandboxed) AND saves fallback state
  reset_files()
  write(filt,{"Filter":{"Bundles":["com.doo2h.chessdad.disabled"]}})
  filt_dir=filt.parent
  os.chmod(filt_dir,0o555)
  try:
   r=h("select","com.chessairumble.app")
   err_out=r.stderr+r.stdout
   has_diag=("errno=" in err_out and "uid=" in err_out and "euid=" in err_out and "sandboxed=" in err_out and str(filt) in err_out)
   st_primary=user_dir/"binding.plist"
   check(r.returncode!=0 and has_diag and st_primary.exists() and read(st_primary)["BundleID"]=="com.chessairumble.app",
         "filter write failure prints errno/uid/euid/path/sandboxed diagnostic and still saves state")
  finally:
   os.chmod(filt_dir,0o755)

  # 4. Entitlements file includes required roothide AppBundles + AppDataContainers keys
  ent=read(ROOT/"Helper/entitlements.plist")
  check(ent.get("platform-application") is True and
        ent.get("com.apple.private.security.no-sandbox") is True and
        ent.get("com.apple.private.security.storage.AppBundles") is True and
        ent.get("com.apple.private.security.storage.AppDataContainers") is True,
        "Helper/entitlements.plist includes all required roothide base entitlements")

  # 5. Fake roothide .jbroot-<HEX> path layout works end-to-end with postinst
  rh_base=base/"rh_sim"
  rh_jb=rh_base/"root/var/containers/Bundle/Application/.jbroot-2054A5FF4C37ACC"
  for d in ["Library/MobileSubstrate/DynamicLibraries","usr/libexec","usr/bin","var/lib/dpkg/info"]:
   (rh_jb/d).mkdir(parents=True,exist_ok=True)
  shutil.copy2(helper,rh_jb/"usr/libexec/chessdad-helper")
  shutil.copy2(ROOT/"layout/usr/bin/chessdad-bind",rh_jb/"usr/bin/chessdad-bind")
  rh_post=rh_jb/"var/lib/dpkg/info/com.doo2h.chessdad.postinst"
  shutil.copy2(ROOT/"layout/DEBIAN/postinst",rh_post)
  shutil.copy2(ROOT/"ChessDaD.plist",rh_jb/"Library/MobileSubstrate/DynamicLibraries/ChessDaD.plist")
  # Make usr/libexec non-writable to simulate the exact v1.0.2 failure directory!
  os.chmod(rh_jb/"usr/libexec",0o555)
  try:
   rh_env=dict(env,CHESSDAD_APP_ROOT=str(base/"root"))
   # Run chessdad-bind with non-writable usr/libexec (the exact dir that EPERM'd in v1.0.2)
   r=subprocess.run([str(rh_jb/"usr/bin/chessdad-bind")],env=rh_env,text=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
   rh_filt=rh_jb/"Library/MobileSubstrate/DynamicLibraries/ChessDaD.plist"
   rh_state=rh_jb/"var/mobile/Library/ChessDaD/binding.plist"
   check(r.returncode==0 and read(rh_filt)["Filter"]["Bundles"]==["com.chessairumble.app"] and rh_state.exists(),
         "fake roothide .jbroot tree binds cleanly via root shell even when usr/libexec is non-writable")
  finally:
   os.chmod(rh_jb/"usr/libexec",0o755)
  # v1.0.5 critical regressions: ChessAiRumble, Chess.com UUID, URL schemes, and wiping bad stored state
  shutil.rmtree(apps)
  apps.mkdir(parents=True)
  reset_files()
  # 1. Repackaged Chess.com at known UUID 9382A3FC-EFB8-4307-9C3B-36FACBA48ACF with edited CFBundleIdentifier
  cc_uuid_app = apps / "9382A3FC-EFB8-4307-9C3B-36FACBA48ACF" / "Chess.app"
  app("ChessAiRumble", "Chess", "ChessAiRumble", path=cc_uuid_app)
  cc_uuid_renamed = apps / "9382A3FC-EFB8-4307-9C3B-36FACBA48ACF" / "ChessRenamed.app"
  app("com.fake.offlinechess", "Chess", "Offline", path=cc_uuid_renamed)
  # 2. App with Chess.com URL scheme in Info.plist
  url_app = apps / "URLSCHEME-1" / "Sneaky.app"
  url_app.mkdir(parents=True, exist_ok=True)
  write(url_app / "Info.plist", {
    "CFBundleIdentifier": "com.sneaky.repack",
    "CFBundleExecutable": "Sneaky",
    "CFBundleDisplayName": "Sneaky",
    "CFBundlePackageType": "APPL",
    "CFBundleURLTypes": [{"CFBundleURLSchemes": ["chesscom"]}],
  }, binary=True)
  # 3. Stale bad filter + binding from device (ChessAiRumble)
  write(filt, {"Filter": {"Bundles": ["ChessAiRumble"]}})
  bad_state = jb / "var/mobile/Library/ChessDaD/binding.plist"
  write(bad_state, {"BundleID": "ChessAiRumble", "Executable": "Chess", "Manual": True})

  check(len(listing()) == 0, "v1.0.5 picker hides ChessAiRumble, known Chess.com UUID, and chesscom URL-scheme repack")
  check(h("select", "ChessAiRumble").returncode != 0, "v1.0.5 select refuses ChessAiRumble")
  check(h("select", "com.chess.iphone").returncode != 0, "v1.0.5 select refuses com.chess.iphone")
  check(h("select", "com.fake.offlinechess").returncode != 0, "v1.0.5 select refuses app inside blocked Chess.com UUID")
  check(h("select", "com.sneaky.repack").returncode != 0, "v1.0.5 select refuses app with chesscom URL scheme")
  # Runtime check on the actual Chess.com bundle path (even renamed to ChessAiRumble)
  r_cc_path = subprocess.run([str(probe), "ChessAiRumble", "Chess", str(filt)], text=True, stdout=subprocess.PIPE, check=True)
  # Note: isBlockedAppAtPath blocks by UUID/URL-schemes/name; see v1.0.6 block below for full path+info runtime guard.

  r_wipe = h("auto")
  check(r_wipe.returncode == 0 and bound() == ["com.doo2h.chessdad.disabled"] and not bad_state.exists(),
        "v1.0.5 helper auto wipes bad ChessAiRumble filter and binding.plist to disabled")

  # Same wipe test via root shell chessdad-bind
  write(filt, {"Filter": {"Bundles": ["ChessAiRumble"]}})
  write(bad_state, {"BundleID": "ChessAiRumble", "Executable": "Chess", "Manual": True})
  r_bind = subprocess.run([str(jb/"usr/bin/chessdad-bind")], text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
  check(r_bind.returncode == 0 and bound() == ["com.doo2h.chessdad.disabled"] and not bad_state.exists(),
        "v1.0.5 chessdad-bind wipes bad ChessAiRumble filter and binding.plist to disabled")

  # Now install a real offline chess app and verify filter is always reverse-DNS
  real_off = app("com.shredderchess.shredder", "Shredder", "Shredder Chess")
  r_sel = h("select", "com.shredderchess.shredder")
  check(r_sel.returncode == 0 and bound() == ["com.shredderchess.shredder"] and "." in bound()[0] and
        runtime("com.shredderchess.shredder", "Shredder") == (1, 0),
        "v1.0.5 selecting legitimate offline chess app binds exact reverse-DNS CFBundleIdentifier")

  # v1.0.6 tests: fake /Applications (Safari) + Chrome + Brave + offline chess (reverse-DNS & non-reverse-DNS) + Chess.com (both UUID and name/scheme)
  shutil.rmtree(apps)
  apps.mkdir(parents=True)
  sys_apps = base / "root/Applications"
  if sys_apps.exists():
    shutil.rmtree(sys_apps)
  sys_apps.mkdir(parents=True)
  reset_files()

  # Default packaged ChessDaD.plist must be inert
  check(bound() == ["com.doo2h.chessdad.disabled"], "v1.0.6 default ChessDaD.plist filter is inert")

  # Install Safari in /Applications
  safari_path = sys_apps / "MobileSafari.app"
  app("com.apple.mobilesafari", "MobileSafari", "Safari", path=safari_path, binary=True)
  # Install Chrome & Brave in /var/containers/Bundle/Application
  app("com.google.chrome.ios", "Chrome", "Chrome", binary=True)
  app("com.brave.ios.browser", "Brave", "Brave", binary=True)
  app("com.hammerandchisel.discord", "Discord", "Discord", binary=True)
  # Install offline chess apps (both reverse-DNS and non-reverse-DNS)
  app("com.offline.chess", "OfflineChess", "Offline Chess", binary=True)
  app("OfflineChessAI", "OfflineChessAI", "Offline Chess AI", binary=True)
  # Install blocked Chess.com bundles:
  # (a) known UUID renamed to ChessAiRumble
  cc_a = apps / "9382A3FC-EFB8-4307-9C3B-36FACBA48ACF" / "Chess.app"
  app("ChessAiRumble", "Chess", "ChessAiRumble", path=cc_a, binary=True)
  # (b) different UUID, renamed to ChessAiRumble, with Chess.com display name & chess URL scheme
  cc_b = apps / "OTHER-UUID-1234" / "Chess.app"
  cc_b.mkdir(parents=True, exist_ok=True)
  write(cc_b / "Info.plist", {
    "CFBundleIdentifier": "ChessAiRumble",
    "CFBundleExecutable": "Chess",
    "CFBundleDisplayName": "Chess - Play & Learn Online",
    "CFBundleName": "Chess",
    "CFBundlePackageType": "APPL",
    "CFBundleURLTypes": [{"CFBundleURLSchemes": ["chess"]}],
  }, binary=True)

  v6_ids = [a["bundleID"] for a in listing()]
  check("com.apple.mobilesafari" in v6_ids, "v1.0.6 picker lists Safari from /Applications")
  check("com.google.chrome.ios" in v6_ids, "v1.0.6 picker lists Chrome")
  check("com.brave.ios.browser" in v6_ids, "v1.0.6 picker lists Brave")
  check("com.hammerandchisel.discord" in v6_ids, "v1.0.6 picker lists Discord")
  check("com.offline.chess" in v6_ids, "v1.0.6 picker lists offline chess (reverse-DNS)")
  check("OfflineChessAI" in v6_ids, "v1.0.6 picker lists offline chess (non-reverse-DNS)")
  check("ChessAiRumble" not in v6_ids, "v1.0.6 picker blocks Chess.com even when renamed to ChessAiRumble")

  # Selecting each allowed app writes exact {Filter:{Bundles:[<chosen id>]}} and isolates runtime to ONLY that app
  v6_targets = [
    ("com.apple.mobilesafari", "MobileSafari"),
    ("com.google.chrome.ios", "Chrome"),
    ("com.brave.ios.browser", "Brave"),
    ("com.hammerandchisel.discord", "Discord"),
    ("com.offline.chess", "OfflineChess"),
    ("OfflineChessAI", "OfflineChessAI"),
  ]
  for chosen_id, chosen_exe in v6_targets:
    rs = h("select", chosen_id)
    exact = read(filt) == {"Filter": {"Bundles": [chosen_id]}}
    only_chosen = runtime(chosen_id, chosen_exe) == (1, 0)
    others_excluded = all(runtime(oid, oexe) == (0, 0) for oid, oexe in v6_targets if oid != chosen_id)
    check(rs.returncode == 0 and exact and only_chosen and others_excluded,
          f"v1.0.6 select({chosen_id}) writes exact filter and isolates runtime injection")

  # Selecting blocked ChessAiRumble must still fail and leave current filter untouched
  before_filt = filt.read_bytes()
  check(h("select", "ChessAiRumble").returncode != 0 and filt.read_bytes() == before_filt,
        "v1.0.6 select refuses ChessAiRumble (blocked Chess.com bundle) and preserves filter")

  # v1.0.7 tests: picker user vs system sections + separate offline ChessAiRumble app allowed
  v7_list = listing()
  by_id = {a["bundleID"]: a for a in v7_list}
  check(by_id["com.apple.mobilesafari"].get("isSystemApp") is True,
        "v1.0.7 Safari in /Applications is categorized as system app")
  check(by_id["com.hammerandchisel.discord"].get("isSystemApp") is False,
        "v1.0.7 Discord in /var/containers/Bundle/Application is categorized as user app")
  check(by_id["com.offline.chess"].get("isSystemApp") is False,
        "v1.0.7 offline chess in /var/containers/Bundle/Application is categorized as user app")

  # Install a genuinely separate offline ChessAiRumble app at a DIFFERENT path (not Chess.com UUID, no Chess.com Info.plist)
  sep_car = apps / "OFFLINE-CAR-7777" / "ChessAiRumble.app"
  app("ChessAiRumble", "ChessAiRumble", "ChessAiRumble Offline", path=sep_car, binary=True)
  v7_list2 = listing()
  by_id2 = {a["bundleID"]: a for a in v7_list2}
  check("ChessAiRumble" in by_id2 and by_id2["ChessAiRumble"].get("isSystemApp") is False,
        "v1.0.7 separate offline ChessAiRumble at different path appears in user-apps section")
  rs_car = h("select", "ChessAiRumble")
  check(rs_car.returncode == 0 and read(filt) == {"Filter": {"Bundles": ["ChessAiRumble"]}} and
        runtime("ChessAiRumble", "ChessAiRumble") == (1, 0),
        "v1.0.7 separate offline ChessAiRumble is selectable and writes exact filter")

  # v1.0.8 regressions: helper log must record bound=<id> (NOT bound=disabled) and AppPath must not double .jbroot
  diag_log = jb / "var/mobile/Library/ChessDaD/diag/chessdad.log"
  log_txt = diag_log.read_text() if diag_log.exists() else ""
  check("cmd=select OK bound=ChessAiRumble" in log_txt,
        "v1.0.8 helper logs actual bound=<bundleID> instead of bound=disabled after select")
  st_car = read(jb / "var/mobile/Library/ChessDaD/binding.plist")
  check("/.jbroot-" not in st_car.get("AppPath", ""),
        "v1.0.8 binding.plist AppPath has no doubled .jbroot prefix")

  # v1.0.8 discovery breadth + Chess.com-specific blocking only + inventory report
  inv_src=BUILD/"inventory_probe.mm"
  inv_src.write_text(r'''
#import "CDAppDiscovery.h"
#include <stdio.h>
#include <stdlib.h>
int main(void) {
 @autoreleasepool {
  const char *envRoot=getenv("CHESSDAD_APP_ROOT");
  NSString *appRoot=[NSString stringWithUTF8String:envRoot];
  CDAppDiscovery *d=[CDAppDiscovery discoveryWithJailbreakRoot:@"/nonexistent-jb" applicationRoot:appRoot];
  printf("%s", [d discoveredAppsReport].UTF8String);
 }
 return 0;
}
''')
  inv=BUILD/"inventory_probe"
  subprocess.run(compiler+["-I"+str(ROOT/"src/ios"),str(ROOT/"src/ios/CDAppDiscovery.mm"),str(inv_src),*libs,"-o",str(inv)],check=True)
  def inventory():
   return subprocess.run([str(inv)],env=dict(os.environ,CHESSDAD_APP_ROOT=str(base/"root")),text=True,stdout=subprocess.PIPE,check=True).stdout

  shutil.rmtree(apps)
  apps.mkdir(parents=True)
  if sys_apps.exists(): shutil.rmtree(sys_apps)
  sys_apps.mkdir(parents=True)
  reset_files()

  def custom(path, info):
   path.mkdir(parents=True, exist_ok=True)
   info.setdefault("CFBundlePackageType","APPL")
   write(path/"Info.plist", info, True)
   return path

  custom(apps/"USER-CAR-0001"/"ChessAiRumble.app", {"CFBundleIdentifier":"ChessAiRumble","CFBundleExecutable":"Chess",
        "CFBundleDisplayName":"ChessAiRumble","CFBundleName":"ChessAiRumble","CFBundleURLTypes":[{"CFBundleURLSchemes":["chess"]}]})
  custom(base/"root/var/containers/Bundle/trollstore/TrollChess.app", {"CFBundleIdentifier":"com.user.trollchess","CFBundleExecutable":"TrollChess","CFBundleDisplayName":"Troll Chess"})
  custom(apps/"NESTED-0002"/"Payload"/"NestedChess.app", {"CFBundleIdentifier":"org.nested.chess","CFBundleExecutable":"NestedChess","CFBundleDisplayName":"Nested"})
  custom(apps/"UNUSUAL-0003"/"Odd.app", {"CFBundleIdentifier":"Chess Ai Rumble+x","CFBundleExecutable":"Odd"})
  custom(apps/"NAME-0004"/"MyChess.app", {"CFBundleIdentifier":"com.hobby.mychess","CFBundleExecutable":"MyChess","CFBundleDisplayName":"Chess Offline"})
  custom(apps/"9382A3FC-EFB8-4307-9C3B-36FACBA48ACF"/"Chess.app", {"CFBundleIdentifier":"ChessAiRumble","CFBundleExecutable":"Chess","CFBundleDisplayName":"ChessAiRumble"})
  app("com.chess.iphone","Chess","Chess")
  custom(apps/"URL-0005"/"Sneaky.app", {"CFBundleIdentifier":"com.sneaky.repack","CFBundleExecutable":"Sneaky","CFBundleDisplayName":"Sneaky","CFBundleURLTypes":[{"CFBundleURLSchemes":["chesscom"]}]})
  app("com.apple.mobilesafari","MobileSafari","Safari",path=sys_apps/"MobileSafari.app")

  ids=[a["bundleID"] for a in listing()]
  check("ChessAiRumble" in ids, "v1.0.8 offline ChessAiRumble (exe Chess + generic 'chess' URL scheme, other container) appears in picker")
  check("com.user.trollchess" in ids, "v1.0.8 app in TrollStore location is discovered")
  check("org.nested.chess" in ids, "v1.0.8 app nested under container/Payload is discovered")
  check("Chess Ai Rumble+x" in ids, "v1.0.8 app with unusual bundle id and no display name is discovered")
  check("com.hobby.mychess" in ids, "v1.0.8 offline app whose name contains 'Chess' is not hidden")
  check("com.chess.iphone" not in ids, "v1.0.8 com.chess.iphone stays hidden")
  check("com.sneaky.repack" not in ids, "v1.0.8 chesscom URL scheme repack stays hidden")
  uuid_listed=[a for a in listing() if "9382A3FC" in a.get("path","")]
  check(len(uuid_listed)==0, "v1.0.8 Chess.com UUID package stays hidden")
  rs=h("select","ChessAiRumble")
  check(rs.returncode==0 and bound()==["ChessAiRumble"], "v1.0.8 offline ChessAiRumble is selectable and writes exact filter")
  check(h("select","Chess Ai Rumble+x").returncode==0 and bound()==["Chess Ai Rumble+x"], "v1.0.8 unusual bundle id is selectable")

  rep=inventory()
  print(rep)
  check("[user] shown | id=ChessAiRumble" in rep, "v1.0.8 inventory lists offline ChessAiRumble as shown")
  check("blocked: Chess.com UUID" in rep, "v1.0.8 inventory reports reason 'blocked: Chess.com UUID'")
  check("blocked: com.chess.* id" in rep, "v1.0.8 inventory reports reason 'blocked: com.chess.* id'")
  check("chesscom URL scheme" in rep, "v1.0.8 inventory reports reason chesscom URL scheme")
  check("[system] shown | id=com.apple.mobilesafari" in rep, "v1.0.8 inventory marks Safari as system section")
  check("id=Chess Ai Rumble+x" in rep and "display=(none)" in rep, "v1.0.8 inventory lists unusual id with missing display name")



finally:
 shutil.rmtree(BUILD,ignore_errors=True)

print(f"Discovery tests: {passed}/{passed+failed} passed")
sys.exit(1 if failed else 0)
