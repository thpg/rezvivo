"""Build an isolated Android ARM64 APK using the CGE/FPC toolchain.

Requires a working FPC aarch64-android cross compiler on PATH, Android SDK/NDK,
JDK 17 and the project's CGE patches. Mobile and shared rendering patches are checked
and applied when needed before compiling or packaging.
Never modifies release metadata, user settings or the Windows executable.
"""
from pathlib import Path
import argparse,hashlib,json,os,re,shutil,subprocess,xml.etree.ElementTree as ET
from installer_assets import runtime_assets,validate_asset_links

ROOT=Path(__file__).resolve().parents[1]

def run(args,cwd):
    subprocess.run([str(x) for x in args],cwd=cwd,check=True)

def verify_public_trial(apk):
    """Check the packaged manifest, since the signing variant is named debug."""
    binary = 'aapt.exe' if os.name == 'nt' else 'aapt'
    aapt = shutil.which(binary)
    if not aapt:
        sdk = os.environ.get('ANDROID_HOME') or os.environ.get('ANDROID_SDK_ROOT')
        if sdk:
            versions = (Path(sdk)/'build-tools').glob('*/'+binary)
            aapt = max(versions, key=lambda p: tuple(map(int, re.findall(r'\d+', p.parent.name))),
                       default=None)
    if not aapt:
        raise RuntimeError('Android SDK build-tools (aapt) required to verify the public trial')
    manifest = subprocess.check_output([str(aapt), 'dump', 'badging', str(apk)])
    if b'application-debuggable' in manifest or b'package: name=' not in manifest:
        raise ValueError('Public trial failed the packaged manifest check')


def mobile_patches():
    patches=[ROOT.parent/'Osm3d'/name for name in ('cge-opengles3.patch','cge-android-permissions.patch','cge-scissor-context-close.patch','cge-android-back-navigation.patch','cge-android-gamepad.patch','cge-android-input-compile.patch','cge-traverse-worker-stack.patch','cge-android-shader-jobs.patch','cge-synchronous-download-threading.patch')]
    patches.append(ROOT.parent/'Bikeparametric/cge-warmup-binding-cache.patch')
    patches.append(ROOT.parent/'Osm3d/cge-static-ground-bulk-arrays.patch')
    patches.append(ROOT.parent/'Osm3d/cge-resource-warmup-slices.patch')
    patches.append(ROOT.parent/'Osm3d/cge-static-occlusion.patch')
    patches.append(ROOT.parent/'Osm3d/cge-camera-warmup-liveness.patch')
    patches.append(ROOT.parent/'Osm3d/cge-screen-effect-residency.patch')
    patches.extend(ROOT.parent/'Osm3d'/name for name in (
        'cge-streamed-ground-upload.patch', 'cge-empty-mesh-render.patch',
        'cge-character-compute-preparation.patch', 'cge-prepared-ground-array-adoption.patch',
        'cge-native-rtx-instance-ranges.patch'))
    patches.append(ROOT.parent/'Bikeparametric/cge-character-warmup-catalog.patch')
    patches.append(ROOT.parent/'Osm3d/cge-screen-emission-coverage.patch')
    patches.append(ROOT.parent/'Osm3d/cge-rider-mesh-preparation.patch')
    patches.append(ROOT.parent/'Osm3d/cge-prepared-camera-depth.patch')
    patches.append(ROOT.parent/'Osm3d/cge-android-draw-cache.patch')
    patches.append(ROOT.parent/'Osm3d/cge-static-normal-alias.patch')
    patches.append(ROOT.parent/'Osm3d/cge-staged-ground-transfer.patch')
    patches.append(ROOT.parent/'Osm3d/cge-share-occlusion-result.patch')
    patches.append(ROOT.parent/'Osm3d/cge-async-static-mesh.patch')
    patches.append(ROOT.parent/'Osm3d'/'cge-android-depth-precision.patch')
    return patches


def file_sha256(path):
    digest=hashlib.sha256()
    with path.open('rb') as stream:
        for chunk in iter(lambda:stream.read(1024*1024),b''):digest.update(chunk)
    return digest.hexdigest()


def verify_engine_state(engine,state_path,patches):
    state=json.loads(state_path.read_text(encoding='utf-8'))
    def state_digest(path):
        if state.get('line_endings') == 'lf':
            return hashlib.sha256(path.read_bytes().replace(b'\r\n', b'\n')).hexdigest()
        return file_sha256(path)
    expected={patch.name:state_digest(patch) for patch in patches}
    if state.get('schema')!=1 or state.get('patches')!=expected:
        raise ValueError('Android CGE state does not pin the current patch set')
    paths=set()
    for patch in patches:
        paths.update(re.findall(r'^\+\+\+ b/([^\r\n\t]+)',patch.read_text(encoding='utf-8-sig'),re.M))
    hashes=state.get('files',{})
    if not paths or set(hashes)!=paths:
        raise ValueError('Android CGE state does not cover the current patch targets')
    for path in sorted(paths):
        target=engine/path
        if not target.resolve().is_relative_to(engine) or not target.is_file() or state_digest(target)!=hashes[path]:
            raise ValueError('Integrated Android CGE does not match the reviewed engine state: '+path)
    print('Verified integrated Android CGE state:',len(paths),'files',flush=True)


def ensure_mobile_patches(engine,state_path=None):
    patches=mobile_patches()
    if state_path is not None:
        verify_engine_state(engine,state_path,patches)
        return
    for patch in patches:
        name=patch.name
        command=['git','apply','--ignore-space-change']
        applied=subprocess.run(command+['--reverse','--check',str(patch)],cwd=engine,capture_output=True)
        if applied.returncode==0:continue
        # The shader worker extends the earlier input-draining patch. Its
        # verified final state already includes that prerequisite, although
        # the original prerequisite's context lines have since changed.
        if name=='cge-android-input-compile.patch':
            successor=ROOT.parent/'Osm3d/cge-android-shader-jobs.patch'
            if subprocess.run(command+['--reverse','--check',str(successor)],cwd=engine,capture_output=True).returncode==0:
                continue
        # Liveness extends the sliced resource pass. Recognize its final
        # state when the prerequisite's old context no longer reverse-applies.
        if name=='cge-resource-warmup-slices.patch':
            successor=ROOT.parent/'Osm3d/cge-camera-warmup-liveness.patch'
            if subprocess.run(command+['--reverse','--check',str(successor)],cwd=engine,capture_output=True).returncode==0:
                continue
        check=subprocess.run(command+['--check',str(patch)],cwd=engine,capture_output=True)
        if check.returncode!=0:
            raise RuntimeError('CGE patch needs review: '+name+'\n'+check.stderr.decode(errors='replace'))
        run(command+[str(patch)],engine)

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--engine',type=Path,required=True)
    ap.add_argument('--out',type=Path,required=True)
    ap.add_argument('--native-library',type=Path,help='Package an already compiled ARM64 library; optional')
    ap.add_argument('--native-manifest',type=Path,help='Verify the precompiled library using its build report')
    ap.add_argument('--engine-state',type=Path,help='Verify the exact contents of a reviewed integrated CGE snapshot')
    ap.add_argument('--compiler-option',action='append',default=[])
    ap.add_argument('--stage-only',action='store_true')
    ap.add_argument('--public-trial',action='store_true',
                    help='Use the trial signing configuration with Android debugging disabled')
    args=ap.parse_args()
    if args.native_manifest and not args.native_library:ap.error('--native-manifest requires --native-library')
    stage=args.out.resolve();stage.mkdir(parents=True,exist_ok=True)
    marker=stage/'.rezvivo-android-stage'
    if not marker.exists() and any(stage.iterdir()):
        raise ValueError('Choose an empty Android output directory')
    marker.write_text(str(ROOT),encoding='utf-8')
    engine=args.engine.resolve()
    state = args.engine_state
    locks = ROOT.parent/'dependencies'
    if state is None and (locks/'android-engine.json').is_file():
        head = subprocess.run(['git', '-C', str(engine), 'rev-parse', 'HEAD'], capture_output=True, text=True)
        if head.returncode == 0 and head.stdout.strip() == json.loads((locks/'engine.json').read_text())['commit']:
            state = locks/'android-engine.json'
    ensure_mobile_patches(engine,state)
    service=engine/'tools/build-tool/data/android/services/rezvivo'
    # This is a project-owned CGE Java service, with no edits to engine Java.
    shutil.copytree(ROOT/'platforms/android/service',service,dirs_exist_ok=True)
    files=[];digest=hashlib.sha256()
    for source,relative in runtime_assets(ROOT):
        # Offline Windows speech recognition cannot run on Android. Do not
        # ship its DLLs or a 200 MiB unused language model in the mobile APK.
        # Neural suit inference currently requires desktop OpenGL 4.3 compute;
        # its GLES implementation always falls back to the ordinary rider.
        # Character material samples require desktop draw-coverage receipts.
        if relative.parts[1] in ('speech', 'neural-riders', 'character-samples'):continue
        target=stage/relative;target.parent.mkdir(parents=True,exist_ok=True)
        shutil.copy2(source,target)
        name=relative.relative_to('data').as_posix()
        digest.update(name.encode('utf-8'));digest.update(b'\0')
        with target.open('rb') as stream:
            for chunk in iter(lambda:stream.read(1024*1024),b''):digest.update(chunk)
        files.append(relative)
    # Refuse a stale extra asset instead of silently putting obsolete/private
    # files into a subsequent package. Output directories are disposable.
    allowed={p.as_posix() for p in files}|{'data/rezvivo-assets.txt'}
    extra=[p for p in (stage/'data').rglob('*') if p.is_file() and p.relative_to(stage).as_posix() not in allowed]
    if extra:raise ValueError('Stale staged assets; use a fresh output directory: '+str(extra[0]))
    validate_asset_links(stage,[p.as_posix() for p in files])
    (stage/'data/rezvivo-assets.txt').write_text(digest.hexdigest()+'\n'+'\n'.join(p.relative_to('data').as_posix() for p in files)+'\n',encoding='utf-8')
    tree=ET.parse(ROOT/'CastleEngineManifest.xml');project=tree.getroot()
    release=json.loads((ROOT/'release-android.json').read_text(encoding='utf-8'))
    if not re.fullmatch(r'[0-9a-z.-]+',release['version']) or not 0 < release['build'] <= 2147483647:
        raise ValueError('Invalid Android version or build')
    # The native library and Android package must report the same version.
    # Updating desktop metadata must not reset the independent Android build.
    constants=(ROOT/'code/GameBuildInfo.pas').read_text(encoding='utf-8-sig')
    android=re.search(r'\{\$ifdef ANDROID\}(.*?)\{\$else\}',constants,re.S|re.I)
    if android is None or not re.search(r"ClientVersion\s*=\s*'"+re.escape(release['version'])+r"'",android[1]) or not re.search(r'ClientBuild\s*=\s*'+str(release['build'])+r'\s*;',android[1]):
        raise ValueError('GameBuildInfo Android constants do not match release-android.json; regenerate release metadata')
    project.find('version').set('value',release['version'])
    project.find('version').set('code',str(release['build']))
    project.set('standalone_source',str(ROOT/project.get('standalone_source')))
    for path in project.findall('compiler_options/search_paths/path'):
        path.set('value',str((ROOT/path.get('value')).resolve()))
    # Last -Fu takes precedence. Both editor and game contain AvatarGait;
    # always choose the shared current game gait, as the desktop DPR does.
    paths=project.find('compiler_options/search_paths')
    for value in ('../avatareditor-avatar','../Bikeparametric'):
        ET.SubElement(paths,'path',value=str((ROOT/value).resolve()))
    tree.write(stage/'CastleEngineManifest.xml',encoding='utf-8',xml_declaration=True)
    print('Android resources:',len(files),'MiB:',round(sum((stage/p).stat().st_size for p in files)/2**20,1),flush=True)
    if args.stage_only:return
    binary=engine/'bin'/('castle-engine.exe' if os.name=='nt' else 'castle-engine')
    command=[binary,'--project='+str(stage),'--os=android','--cpu=aarch64','--compiler=fpc']
    command+=['--compiler-option='+value for value in args.compiler_option]
    if args.native_library:
        expected_native_sha=None
        if args.native_manifest:
            native_report=json.loads(args.native_manifest.read_text(encoding='utf-8'))
            if (native_report.get('version')!=release['version'] or native_report.get('build')!=release['build'] or
                    native_report.get('abi')!='arm64-v8a' or native_report.get('sha256')!=file_sha256(args.native_library)):
                raise ValueError('Android native library does not match the build report and release metadata')
            expected_native_sha=native_report['sha256']
        native=stage/'castle-engine-output/android/libthird_person_navigation_android_aarch64.so'
        native.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(args.native_library,native)
        if expected_native_sha and file_sha256(native)!=expected_native_sha:
            raise ValueError('Android native library changed while being staged')
    else:run(command+['compile'],stage)
    # CGE selects the existing signing configuration by build type.
    # Gradle handles the independent debugging flag for the public APK.
    if args.public_trial:
        # Python normalizes environment keys to uppercase on Windows.
        # The part after the Gradle prefix is a case-sensitive property.
        os.environ['ORG_GRADLE_PROJECT_REZVIVO_PUBLIC_TRIAL']='true'
    run(command+['--assume-compiled','--mode=debug','package'],stage)
    if args.public_trial:
        apk = stage/(project.get('name')+'-'+release['version']+'-android-debug.apk')
        verify_public_trial(apk)

if __name__=='__main__':main()
