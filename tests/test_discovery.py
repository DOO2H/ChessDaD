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
 subprocess.run(compiler+[str(ROOT/"src/ios/CDAppDiscovery.mm"),str(ROOT/"src/helper/main.mm"),*libs,"-o",str(helper)],check=True)
 probe_src=BUILD/"runtime_probe.mm"
 probe_src.write_text(r'''
#import "CDAppDiscovery.h"
#include <stdio.h>
int main(int argc,char **argv) {
 @autoreleasepool {
  if(argc!=4)return 2;
  NSString *bid=[NSString stringWithUTF8String:argv[1]];
  NSString *exe=[NSString stringWithUTF8String:argv[2]];
  NSString *path=[NSString stringWithUTF8String:argv[3]];
  NSData *data=[NSData dataWithContentsOfFile:path];
  NSDictionary *filter=data?[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL]:nil;
  BOOL target=[CDAppDiscovery isRuntimeTarget:bid executable:exe filter:filter];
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
   for n in ["chessdad-binding.plist","chessdad-previous-filter.plist"]:
    (jb/"usr/libexec"/n).unlink(missing_ok=True)

  reset_files()
  app("org.example.notes","Notes","ChessAIRumble")
  r=h("auto")
  check(r.returncode==0 and not listing() and bound()==["com.chessairumble.app"],
        "display name alone does not identify a target")
  check(runtime("org.example.notes","Notes")[0]==0,"runtime ignores misleading display name")

  target=app("com.chessairumble.app","MainGame","ChessAIRumble",binary=True)
  r=subprocess.run([str(jb/"usr/bin/chessdad-bind")],text=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
  check(r.returncode==0 and bound()==["com.chessairumble.app"],"install binder discovers known bundle identifier from binary Info.plist")

  app("com.chessairumble.app","MainGame","فعالية رأس السنة",path=target,binary=False)
  r=h("auto")
  items=listing()
  check(r.returncode==0 and bound()==["com.chessairumble.app"] and runtime("com.chessairumble.app","MainGame")==(1,0),
        "renamed app with the same bundle identifier keeps working")
  check(len(items)==1 and items[0]["displayName"]=="فعالية رأس السنة" and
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
  check(set(ids)=={"org.vendor.chess-rumble","org.example.offlinechess"},"picker hides all blocked online and system applications")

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
  check(h("select","org.example.notes").returncode!=0 and
        h("select","org.example.missingchess").returncode!=0 and
        h("select","../../etc/passwd").returncode!=0 and filt.read_bytes()==saved,
        "helper refuses unrelated, missing and malformed selections")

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
  (jb/"usr/libexec/chessdad-binding.plist").unlink(missing_ok=True)
  app("com.chess.iphone","Chess","ChessAIRumble")
  r=h("auto")
  check(r.returncode==0 and bound()==["com.doo2h.chessdad.disabled"],"blocked existing filter is disabled when no allowed app exists")

  source_files=[ROOT/"layout/usr/bin/chessdad-bind",ROOT/"src/ios/CDModelReader.mm",ROOT/"src/ios/CDScopeGuard.mm",ROOT/"src/ios/Tweak.xm"]
  check(all("CFBundleDisplayName" not in p.read_text() for p in source_files),
        "identification and runtime guard do not read display names")
finally:
 shutil.rmtree(BUILD,ignore_errors=True)

print(f"Discovery tests: {passed}/{passed+failed} passed")
sys.exit(1 if failed else 0)
