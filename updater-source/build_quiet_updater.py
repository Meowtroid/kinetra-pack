from pathlib import Path
import zipfile,subprocess,hashlib,shutil
root=Path(__file__).parent.resolve()
patch=root/'updater-patch'
java=Path(r'C:/Program Files/Eclipse Adoptium/jdk-21.0.9.10-hotspot/bin')
source=root/'runtime/mods/automodpack-mc1.21.1-neoforge-4.0.7.jar'
original=root/'automodpack-original-4.0.7.jar'
if not original.exists(): shutil.copy2(source,original)
asm=list((root/'runtime/libraries/org/ow2/asm').rglob('*.jar'))
libs=list((root/'runtime/libraries').rglob('*.jar'))
cp=';'.join(map(str,[original]+libs))
subprocess.run([str(java/'javac.exe'),'-proc:none','-d',str(patch/'classes'),'-classpath',cp,str(patch/'KinetraUpdateTrust.java'),str(patch/'PatchUpdater.java')],check=True)
entry='pl/skidam/automodpack_loader_core/client/ModpackUpdater.class'
with zipfile.ZipFile(original) as z: (patch/'ModpackUpdater.class').write_bytes(z.read(entry))
subprocess.run([str(java/'java.exe'),'-cp',';'.join(map(str,[patch/'classes']+asm)),'PatchUpdater',str(patch/'ModpackUpdater.class'),str(patch/'ModpackUpdater-patched.class')],check=True)
out=root/'release/mods'/source.name
out.parent.mkdir(parents=True,exist_ok=True)
with zipfile.ZipFile(original) as z,zipfile.ZipFile(out,'w',zipfile.ZIP_DEFLATED) as result:
    for info in z.infolist():
        if info.filename.upper().startswith('META-INF/') and info.filename.upper().endswith(('.SF','.RSA','.DSA')): raise RuntimeError('Signed archive requires another approach')
        result.writestr(info,z.read(info) if info.filename!=entry else (patch/'ModpackUpdater-patched.class').read_bytes())
    result.write(patch/'classes/labs/kinetra/updater/KinetraUpdateTrust.class','labs/kinetra/updater/KinetraUpdateTrust.class')
    result.writestr('KINETRA-CHANGES.txt','Kinetra-specific trust gate, 2026-12-04. Automatic custom-JAR updates only for kinetralabs.mine.gg:10022 when the stored TLS fingerprint matches the pinned verified server. TLS and file hash verification are unchanged. Other servers retain the original confirmation behavior. AutoModpack upstream LGPL-3.0-or-later: https://github.com/Skidamek/AutoModpack. Complete patch sources are included in KINETRA-SOURCE/.')
    for p in patch.glob('*.java'): result.write(p,'KINETRA-SOURCE/'+p.name)
    result.write(root/'build_quiet_updater.py','KINETRA-SOURCE/build_quiet_updater.py')
with zipfile.ZipFile(out) as z: assert z.testzip() is None
print(out,hashlib.sha256(out.read_bytes()).hexdigest())
