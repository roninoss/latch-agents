#!/usr/bin/env python3
"""Generate the native macOS UI test project without third party build tools."""
import hashlib
from pathlib import Path
import plistlib

root = Path(__file__).resolve().parent.parent
project = root / 'LatchE2E.xcodeproj'
project.mkdir(exist_ok=True)
objects = {}

def ident(name):
    return hashlib.sha1(name.encode()).hexdigest()[:24].upper()

def obj(key_name, isa, **values):
    key = ident(key_name)
    objects[key] = dict(isa=isa, **values)
    return key

products = obj('Products', 'PBXGroup', children=[], name='Products', sourceTree='<group>')
sources = obj('Sources', 'PBXGroup', children=[], name='Sources', sourceTree='<group>')
main = obj('Main', 'PBXGroup', children=[sources, products], sourceTree='<group>')
project_id = ident('Project')

base = dict(
    SDKROOT='macosx', MACOSX_DEPLOYMENT_TARGET='14.0', SWIFT_VERSION='5.0',
    CLANG_ENABLE_MODULES='YES', CODE_SIGN_IDENTITY='-', CODE_SIGN_STYLE='Manual',
    ENABLE_APP_SANDBOX='NO', ENABLE_HARDENED_RUNTIME='NO',
    SWIFT_OPTIMIZATION_LEVEL='-Onone', SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG',
    DEBUG_INFORMATION_FORMAT='dwarf', ONLY_ACTIVE_ARCH='YES',
    SWIFT_INCLUDE_PATHS='$(inherited) $(BUILT_PRODUCTS_DIR)',
    GENERATE_INFOPLIST_FILE='YES',
)

def configs(name, extra):
    ids = []
    for mode in ['Debug', 'Release']:
        settings = dict(base, **extra)
        if mode == 'Release':
            settings['SWIFT_OPTIMIZATION_LEVEL'] = '-O'
        ids.append(obj(name + mode, 'XCBuildConfiguration', name=mode, buildSettings=settings))
    return obj(name + 'Configs', 'XCConfigurationList', buildConfigurations=ids,
               defaultConfigurationIsVisible='0', defaultConfigurationName='Debug')

specs = [
    ('LatchCore', 'com.apple.product-type.library.static', 'libLatchCore.a', 'archive.ar',
     list((root / 'Sources/LatchCore').glob('*.swift')),
     dict(PRODUCT_NAME='LatchCore', PRODUCT_MODULE_NAME='LatchCore', DEFINES_MODULE='YES', SKIP_INSTALL='YES'), []),
    ('LatchE2E', 'com.apple.product-type.application', 'LatchE2E.app', 'wrapper.application',
     list((root / 'Sources/Latch').glob('*.swift')),
     dict(PRODUCT_NAME='LatchE2E', PRODUCT_BUNDLE_IDENTIFIER='com.ronintechnologies.LatchForAgents.E2E',
          SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG LATCH_E2E',
          INFOPLIST_KEY_LSUIElement='YES', INFOPLIST_KEY_NSPrincipalClass='NSApplication',
          INFOPLIST_KEY_CFBundleDisplayName='Latch for Agents Tests'), ['LatchCore']),
    ('LatchFixture', 'com.apple.product-type.application', 'LatchFixture.app', 'wrapper.application',
     list((root / 'E2E/Fixture').glob('*.swift')),
     dict(PRODUCT_NAME='LatchFixture', PRODUCT_BUNDLE_IDENTIFIER='com.ronintechnologies.LatchForAgents.Fixture',
          INFOPLIST_KEY_CFBundleDisplayName='Latch for Agents Test Document'), []),
    ('LatchFixtureTwo', 'com.apple.product-type.application', 'LatchFixtureTwo.app', 'wrapper.application',
     list((root / 'E2E/Fixture').glob('*.swift')),
     dict(PRODUCT_NAME='LatchFixtureTwo', PRODUCT_BUNDLE_IDENTIFIER='com.ronintechnologies.LatchForAgents.FixtureTwo',
          INFOPLIST_KEY_CFBundleDisplayName='Latch for Agents Test Document Two'), []),
    ('LatchUITests', 'com.apple.product-type.bundle.ui-testing', 'LatchUITests.xctest', 'wrapper.cfbundle',
     list((root / 'E2E/Tests').glob('*.swift')),
     dict(PRODUCT_NAME='LatchUITests', PRODUCT_BUNDLE_IDENTIFIER='com.ronintechnologies.LatchForAgents.UITests',
          TEST_TARGET_NAME='LatchE2E', SWIFT_EMIT_LOC_STRINGS='NO',
          LATCH_E2E_UID='$(UID)', CODE_SIGN_ENTITLEMENTS='E2E/UITests.entitlements'), ['LatchCore', 'LatchE2E', 'LatchFixture', 'LatchFixtureTwo']),
]

product_refs = {}
for name, _, filename, kind, *_ in specs:
    product_refs[name] = obj(name + 'Product', 'PBXFileReference', explicitFileType=kind,
                             path=filename, sourceTree='BUILT_PRODUCTS_DIR')
    objects[products]['children'].append(product_refs[name])

target_ids = []
for name, product_type, filename, kind, files, settings, dependencies in specs:
    builds = []
    for file in sorted(files):
        path = str(file.relative_to(root))
        ref = obj(path, 'PBXFileReference', lastKnownFileType='sourcecode.swift', path=path, sourceTree='SOURCE_ROOT')
        if ref not in objects[sources]['children']:
            objects[sources]['children'].append(ref)
        builds.append(obj(name + path, 'PBXBuildFile', fileRef=ref))
    phase = obj(name + 'Sources', 'PBXSourcesBuildPhase', buildActionMask='2147483647', files=builds, runOnlyForDeploymentPostprocessing='0')
    frameworks = []
    if 'LatchCore' in dependencies:
        frameworks.append(obj(name + 'LinkCore', 'PBXBuildFile', fileRef=product_refs['LatchCore']))
    link = obj(name + 'Frameworks', 'PBXFrameworksBuildPhase', buildActionMask='2147483647', files=frameworks, runOnlyForDeploymentPostprocessing='0')
    deps = []
    for dependency in dependencies:
        proxy = obj(name + dependency + 'Proxy', 'PBXContainerItemProxy', containerPortal=project_id,
                    proxyType='1', remoteGlobalIDString=ident(dependency + 'Target'), remoteInfo=dependency)
        deps.append(obj(name + dependency + 'Dependency', 'PBXTargetDependency', target=ident(dependency + 'Target'), targetProxy=proxy))
    target_ids.append(obj(name + 'Target', 'PBXNativeTarget', name=name, productName=name,
                         productType=product_type, productReference=product_refs[name],
                         buildConfigurationList=configs(name, settings), buildPhases=[phase, link],
                         buildRules=[], dependencies=deps))

obj('Project', 'PBXProject', attributes={'BuildIndependentTargetsInParallel': 'YES', 'LastUpgradeCheck': '1640'},
    buildConfigurationList=configs('Project', {}), compatibilityVersion='Xcode 14.0',
    developmentRegion='en', hasScannedForEncodings='0', knownRegions=['en', 'Base'],
    mainGroup=main, productRefGroup=products, projectDirPath='', projectRoot='', targets=target_ids)
with (project / 'project.pbxproj').open('wb') as file:
    plistlib.dump(dict(archiveVersion='1', classes={}, objectVersion='56', objects=objects, rootObject=project_id), file, sort_keys=False)

schemes = project / 'xcshareddata/xcschemes'
schemes.mkdir(parents=True, exist_ok=True)
def reference(name, product):
    return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{ident(name + "Target")}" BuildableName="{product}" BlueprintName="{name}" ReferencedContainer="container:LatchE2E.xcodeproj"/>'
entries = ''.join(f'<BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="YES">{reference(name, product)}</BuildActionEntry>' for name, _, product, *_ in specs if name != 'LatchCore')
(schemes / 'LatchE2E.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1640" version="1.3">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>{entries}</BuildActionEntries></BuildAction>
<TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES">
<Testables><TestableReference skipped="NO" parallelizable="NO">{reference('LatchUITests', 'LatchUITests.xctest')}</TestableReference></Testables>
</TestAction>
<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES">
<BuildableProductRunnable runnableDebuggingMode="0">{reference('LatchE2E', 'LatchE2E.app')}</BuildableProductRunnable>
</LaunchAction>
</Scheme>
''')
print(project)
