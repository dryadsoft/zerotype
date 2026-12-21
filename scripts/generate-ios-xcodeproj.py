#!/usr/bin/env python3
"""Generate iOS/ZeroTypeiOS.xcodeproj with ZeroTypeiOS app + ZeroTypeKeyboard extension
sharing the local Swift package ZeroTypeCore."""

from pathlib import Path
import hashlib

ROOT = Path(__file__).resolve().parent.parent
IOS_DIR = ROOT / "iOS"
PROJECT_DIR = IOS_DIR / "ZeroTypeiOS.xcodeproj"
SCHEMES_DIR = PROJECT_DIR / "xcshareddata" / "xcschemes"


def uid(name: str) -> str:
    return hashlib.sha1(f"zerotype-ios:{name}".encode()).hexdigest()[:24].upper()


def q(s: str) -> str:
    if s and all(c.isalnum() or c in "._/" for c in s):
        return s
    escaped = s.replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


def main() -> None:
    PROJECT_DIR.mkdir(parents=True, exist_ok=True)
    SCHEMES_DIR.mkdir(parents=True, exist_ok=True)

    # Identifiers
    project_id = uid("project")
    main_group_id = uid("group:main")
    products_group_id = uid("group:products")
    shared_group_id = uid("group:shared")
    app_group_id = uid("group:app")
    app_audio_group_id = uid("group:app/Audio")
    app_views_group_id = uid("group:app/Views")
    kb_group_id = uid("group:kb")
    local_pkg_ref_id = uid("pkg:ZeroType")

    app_target_id = uid("target:ZeroTypeiOS")
    kb_target_id = uid("target:ZeroTypeKeyboard")
    app_product_id = uid("product:ZeroTypeiOS.app")
    kb_product_id = uid("product:ZeroTypeKeyboard.appex")

    app_pkg_dep_id = uid("pkgdep:app:ZeroTypeCore")
    kb_pkg_dep_id = uid("pkgdep:kb:ZeroTypeCore")
    app_pkg_bf_id = uid("bf:app:ZeroTypeCore")
    kb_pkg_bf_id = uid("bf:kb:ZeroTypeCore")

    embed_bf_id = uid("bf:embed:ZeroTypeKeyboard.appex")
    kb_target_dep_id = uid("targetdep:ZeroTypeKeyboard")
    kb_container_proxy_id = uid("proxy:ZeroTypeKeyboard")

    config_xcconfig_id = uid("fileref:Config.xcconfig")

    # Source files
    shared_files = [
        ("Shared/SharedAppConfig.swift", "SharedAppConfig.swift"),
        ("Shared/DarwinNotificationHelper.swift", "DarwinNotificationHelper.swift"),
    ]
    app_root_files = [
        ("ZeroTypeiOS/ZeroTypeiOSApp.swift", "ZeroTypeiOSApp.swift"),
        ("ZeroTypeiOS/IOSAppController.swift", "IOSAppController.swift"),
    ]
    app_audio_files = [
        ("ZeroTypeiOS/Audio/IOSAudioRecorder.swift", "IOSAudioRecorder.swift"),
    ]
    app_view_files = [
        ("ZeroTypeiOS/Views/ContentView.swift", "ContentView.swift"),
        ("ZeroTypeiOS/Views/DictateView.swift", "DictateView.swift"),
        ("ZeroTypeiOS/Views/HistoryView.swift", "HistoryView.swift"),
        ("ZeroTypeiOS/Views/IOSSettingsView.swift", "IOSSettingsView.swift"),
    ]
    kb_files = [
        ("ZeroTypeKeyboard/KeyboardView.swift", "KeyboardView.swift"),
        ("ZeroTypeKeyboard/KeyboardViewController.swift", "KeyboardViewController.swift"),
    ]

    app_info_plist_id = uid("fileref:ZeroTypeiOS/Info.plist")
    app_entitlements_id = uid("fileref:ZeroTypeiOS/ZeroTypeiOS.entitlements")
    kb_info_plist_id = uid("fileref:ZeroTypeKeyboard/Info.plist")
    kb_entitlements_id = uid("fileref:ZeroTypeKeyboard/ZeroTypeKeyboard.entitlements")

    # Build phase IDs
    app_sources_phase_id = uid("phase:app:sources")
    app_frameworks_phase_id = uid("phase:app:frameworks")
    app_resources_phase_id = uid("phase:app:resources")
    app_embed_phase_id = uid("phase:app:embed")

    kb_sources_phase_id = uid("phase:kb:sources")
    kb_frameworks_phase_id = uid("phase:kb:frameworks")
    kb_resources_phase_id = uid("phase:kb:resources")

    # Config list IDs
    proj_cfg_list_id = uid("cfglist:project")
    proj_dbg_id = uid("cfg:project:Debug")
    proj_rel_id = uid("cfg:project:Release")

    app_cfg_list_id = uid("cfglist:app")
    app_dbg_id = uid("cfg:app:Debug")
    app_rel_id = uid("cfg:app:Release")

    kb_cfg_list_id = uid("cfglist:kb")
    kb_dbg_id = uid("cfg:kb:Debug")
    kb_rel_id = uid("cfg:kb:Release")

    # File references & build files
    file_refs: list[str] = []
    build_files: list[str] = []

    def add_file_ref(fid: str, path: str, name: str, file_type: str, source_tree: str = '"<group>"') -> None:
        file_refs.append(
            f'\t\t{fid} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = {file_type}; name = {q(name)}; path = {q(path)}; sourceTree = {source_tree}; }};'
        )

    def add_source_bf(bf_id: str, fid: str, label: str) -> None:
        build_files.append(
            f'\t\t{bf_id} /* {label} in Sources */ = {{isa = PBXBuildFile; fileRef = {fid} /* {label} */; }};'
        )

    # Products
    file_refs.append(
        f'\t\t{app_product_id} /* ZeroTypeiOS.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = ZeroTypeiOS.app; sourceTree = BUILT_PRODUCTS_DIR; }};'
    )
    file_refs.append(
        f'\t\t{kb_product_id} /* ZeroTypeKeyboard.appex */ = {{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = ZeroTypeKeyboard.appex; sourceTree = BUILT_PRODUCTS_DIR; }};'
    )

    # Config & plist & entitlements
    add_file_ref(config_xcconfig_id, "Config.xcconfig", "Config.xcconfig", "text.xcconfig")
    add_file_ref(app_info_plist_id, "ZeroTypeiOS/Info.plist", "Info.plist", "text.plist.xml")
    add_file_ref(app_entitlements_id, "ZeroTypeiOS/ZeroTypeiOS.entitlements", "ZeroTypeiOS.entitlements", "text.plist.entitlements")
    add_file_ref(kb_info_plist_id, "ZeroTypeKeyboard/Info.plist", "Info.plist", "text.plist.xml")
    add_file_ref(kb_entitlements_id, "ZeroTypeKeyboard/ZeroTypeKeyboard.entitlements", "ZeroTypeKeyboard.entitlements", "text.plist.entitlements")

    app_source_bf_ids: list[str] = []
    kb_source_bf_ids: list[str] = []
    shared_ref_ids: list[str] = []
    app_root_ref_ids: list[str] = []
    app_audio_ref_ids: list[str] = []
    app_view_ref_ids: list[str] = []
    kb_ref_ids: list[str] = []

    for rel, name in shared_files:
        fid = uid(f"fileref:{rel}")
        add_file_ref(fid, rel, name, "sourcecode.swift")
        shared_ref_ids.append(fid)

        bf_app = uid(f"bf:app:{rel}")
        add_source_bf(bf_app, fid, name)
        app_source_bf_ids.append(bf_app)

        bf_kb = uid(f"bf:kb:{rel}")
        add_source_bf(bf_kb, fid, name)
        kb_source_bf_ids.append(bf_kb)

    for rel, name in app_root_files:
        fid = uid(f"fileref:{rel}")
        add_file_ref(fid, rel, name, "sourcecode.swift")
        app_root_ref_ids.append(fid)
        bf = uid(f"bf:app:{rel}")
        add_source_bf(bf, fid, name)
        app_source_bf_ids.append(bf)

    for rel, name in app_audio_files:
        fid = uid(f"fileref:{rel}")
        add_file_ref(fid, rel, name, "sourcecode.swift")
        app_audio_ref_ids.append(fid)
        bf = uid(f"bf:app:{rel}")
        add_source_bf(bf, fid, name)
        app_source_bf_ids.append(bf)

    for rel, name in app_view_files:
        fid = uid(f"fileref:{rel}")
        add_file_ref(fid, rel, name, "sourcecode.swift")
        app_view_ref_ids.append(fid)
        bf = uid(f"bf:app:{rel}")
        add_source_bf(bf, fid, name)
        app_source_bf_ids.append(bf)

    for rel, name in kb_files:
        fid = uid(f"fileref:{rel}")
        add_file_ref(fid, rel, name, "sourcecode.swift")
        kb_ref_ids.append(fid)
        bf = uid(f"bf:kb:{rel}")
        add_source_bf(bf, fid, name)
        kb_source_bf_ids.append(bf)

    # Package product build files & embed build file
    build_files.append(
        f'\t\t{app_pkg_bf_id} /* ZeroTypeCore in Frameworks */ = {{isa = PBXBuildFile; productRef = {app_pkg_dep_id} /* ZeroTypeCore */; }};'
    )
    build_files.append(
        f'\t\t{kb_pkg_bf_id} /* ZeroTypeCore in Frameworks */ = {{isa = PBXBuildFile; productRef = {kb_pkg_dep_id} /* ZeroTypeCore */; }};'
    )
    build_files.append(
        f'\t\t{embed_bf_id} /* ZeroTypeKeyboard.appex in Embed Foundation Extensions */ = {{isa = PBXBuildFile; fileRef = {kb_product_id} /* ZeroTypeKeyboard.appex */; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};'
    )

    def fmt_list(ids: list[str]) -> str:
        return "\n".join(f"\t\t\t\t{i}," for i in ids)

    pbxproj = f"""// !$*UTF8*$!
{{
\tarchiveVersion = 1;
\tclasses = {{
\t}};
\tobjectVersion = 56;
\tobjects = {{

/* Begin PBXBuildFile section */
{chr(10).join(build_files)}
/* End PBXBuildFile section */

/* Begin PBXContainerItemProxy section */
\t\t{kb_container_proxy_id} /* PBXContainerItemProxy */ = {{
\t\t\tisa = PBXContainerItemProxy;
\t\t\tcontainerPortal = {project_id} /* Project object */;
\t\t\tproxyType = 1;
\t\t\tremoteGlobalIDString = {kb_target_id};
\t\t\tremoteInfo = ZeroTypeKeyboard;
\t\t}};
/* End PBXContainerItemProxy section */

/* Begin PBXCopyFilesBuildPhase section */
\t\t{app_embed_phase_id} /* Embed Foundation Extensions */ = {{
\t\t\tisa = PBXCopyFilesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tdstPath = "";
\t\t\tdstSubfolderSpec = 13;
\t\t\tfiles = (
\t\t\t\t{embed_bf_id} /* ZeroTypeKeyboard.appex in Embed Foundation Extensions */,
\t\t\t);
\t\t\tname = "Embed Foundation Extensions";
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXCopyFilesBuildPhase section */

/* Begin PBXFileReference section */
{chr(10).join(file_refs)}
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
\t\t{app_frameworks_phase_id} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{app_pkg_bf_id} /* ZeroTypeCore in Frameworks */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{kb_frameworks_phase_id} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{kb_pkg_bf_id} /* ZeroTypeCore in Frameworks */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
\t\t{main_group_id} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{config_xcconfig_id} /* Config.xcconfig */,
\t\t\t\t{shared_group_id} /* Shared */,
\t\t\t\t{app_group_id} /* ZeroTypeiOS */,
\t\t\t\t{kb_group_id} /* ZeroTypeKeyboard */,
\t\t\t\t{products_group_id} /* Products */,
\t\t\t);
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{products_group_id} /* Products */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{app_product_id} /* ZeroTypeiOS.app */,
\t\t\t\t{kb_product_id} /* ZeroTypeKeyboard.appex */,
\t\t\t);
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{shared_group_id} /* Shared */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{fmt_list(shared_ref_ids)}
\t\t\t);
\t\t\tname = Shared;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{app_group_id} /* ZeroTypeiOS */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{fmt_list(app_root_ref_ids)}
\t\t\t\t{app_audio_group_id} /* Audio */,
\t\t\t\t{app_views_group_id} /* Views */,
\t\t\t\t{app_info_plist_id} /* Info.plist */,
\t\t\t\t{app_entitlements_id} /* ZeroTypeiOS.entitlements */,
\t\t\t);
\t\t\tname = ZeroTypeiOS;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{app_audio_group_id} /* Audio */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{fmt_list(app_audio_ref_ids)}
\t\t\t);
\t\t\tname = Audio;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{app_views_group_id} /* Views */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{fmt_list(app_view_ref_ids)}
\t\t\t);
\t\t\tname = Views;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{kb_group_id} /* ZeroTypeKeyboard */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
{fmt_list(kb_ref_ids)}
\t\t\t\t{kb_info_plist_id} /* Info.plist */,
\t\t\t\t{kb_entitlements_id} /* ZeroTypeKeyboard.entitlements */,
\t\t\t);
\t\t\tname = ZeroTypeKeyboard;
\t\t\tsourceTree = "<group>";
\t\t}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
\t\t{app_target_id} /* ZeroTypeiOS */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {app_cfg_list_id} /* Build configuration list for PBXNativeTarget "ZeroTypeiOS" */;
\t\t\tbuildPhases = (
\t\t\t\t{app_sources_phase_id} /* Sources */,
\t\t\t\t{app_frameworks_phase_id} /* Frameworks */,
\t\t\t\t{app_resources_phase_id} /* Resources */,
\t\t\t\t{app_embed_phase_id} /* Embed Foundation Extensions */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t\t{kb_target_dep_id} /* PBXTargetDependency */,
\t\t\t);
\t\t\tname = ZeroTypeiOS;
\t\t\tpackageProductDependencies = (
\t\t\t\t{app_pkg_dep_id} /* ZeroTypeCore */,
\t\t\t);
\t\t\tproductName = ZeroTypeiOS;
\t\t\tproductReference = {app_product_id} /* ZeroTypeiOS.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
\t\t{kb_target_id} /* ZeroTypeKeyboard */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {kb_cfg_list_id} /* Build configuration list for PBXNativeTarget "ZeroTypeKeyboard" */;
\t\t\tbuildPhases = (
\t\t\t\t{kb_sources_phase_id} /* Sources */,
\t\t\t\t{kb_frameworks_phase_id} /* Frameworks */,
\t\t\t\t{kb_resources_phase_id} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tname = ZeroTypeKeyboard;
\t\t\tpackageProductDependencies = (
\t\t\t\t{kb_pkg_dep_id} /* ZeroTypeCore */,
\t\t\t);
\t\t\tproductName = ZeroTypeKeyboard;
\t\t\tproductReference = {kb_product_id} /* ZeroTypeKeyboard.appex */;
\t\t\tproductType = "com.apple.product-type.app-extension";
\t\t}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t{project_id} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1600;
\t\t\t\tLastUpgradeCheck = 1600;
\t\t\t\tTargetAttributes = {{
\t\t\t\t\t{app_target_id} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;
\t\t\t\t\t}};
\t\t\t\t\t{kb_target_id} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;
\t\t\t\t\t}};
\t\t\t\t}};
\t\t\t}};
\t\t\tbuildConfigurationList = {proj_cfg_list_id} /* Build configuration list for PBXProject "ZeroTypeiOS" */;
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = ko;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\ten,
\t\t\t\tko,
\t\t\t\tBase,
\t\t\t);
\t\t\tmainGroup = {main_group_id};
\t\t\tpackageReferences = (
\t\t\t\t{local_pkg_ref_id} /* XCLocalSwiftPackageReference ".." */,
\t\t\t);
\t\t\tproductRefGroup = {products_group_id} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{app_target_id} /* ZeroTypeiOS */,
\t\t\t\t{kb_target_id} /* ZeroTypeKeyboard */,
\t\t\t);
\t\t}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
\t\t{app_resources_phase_id} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{kb_resources_phase_id} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
\t\t{app_sources_phase_id} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{fmt_list(app_source_bf_ids)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
\t\t{kb_sources_phase_id} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{fmt_list(kb_source_bf_ids)}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXSourcesBuildPhase section */

/* Begin PBXTargetDependency section */
\t\t{kb_target_dep_id} /* PBXTargetDependency */ = {{
\t\t\tisa = PBXTargetDependency;
\t\t\ttarget = {kb_target_id} /* ZeroTypeKeyboard */;
\t\t\ttargetProxy = {kb_container_proxy_id} /* PBXContainerItemProxy */;
\t\t}};
/* End PBXTargetDependency section */

/* Begin XCBuildConfiguration section */
\t\t{proj_dbg_id} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbaseConfigurationReference = {config_xcconfig_id} /* Config.xcconfig */;
\t\t\tbuildSettings = {{
\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tCOPY_PHASE_STRIP = NO;
\t\t\t\tDEBUG_INFORMATION_FORMAT = dwarf;
\t\t\t\tENABLE_TESTABILITY = YES;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tMTL_ENABLE_DEBUG_INFO = INCLUDE_SOURCE;
\t\t\t\tONLY_ACTIVE_ARCH = YES;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)";
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-Onone";
\t\t\t\tSWIFT_VERSION = 6.0;
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{proj_rel_id} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbaseConfigurationReference = {config_xcconfig_id} /* Config.xcconfig */;
\t\t\tbuildSettings = {{
\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;
\t\t\t\tCLANG_ENABLE_MODULES = YES;
\t\t\t\tCOPY_PHASE_STRIP = NO;
\t\t\t\tDEBUG_INFORMATION_FORMAT = "dwarf-with-dsym";
\t\t\t\tENABLE_NS_ASSERTIONS = NO;
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 17.0;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;
\t\t\t\tSWIFT_VERSION = 6.0;
\t\t\t\tVALIDATE_PRODUCT = YES;
\t\t\t}};
\t\t\tname = Release;
\t\t}};
\t\t{app_dbg_id} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbaseConfigurationReference = {config_xcconfig_id} /* Config.xcconfig */;
\t\t\tbuildSettings = {{
\t\t\t\tCODE_SIGN_ENTITLEMENTS = ZeroTypeiOS/ZeroTypeiOS.entitlements;
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = ZeroTypeiOS/Info.plist;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/Frameworks",
\t\t\t\t);
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = "$(BUNDLE_ID_PREFIX).ios";
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSWIFT_EMIT_LOC_STRINGS = YES;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{app_rel_id} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbaseConfigurationReference = {config_xcconfig_id} /* Config.xcconfig */;
\t\t\tbuildSettings = {{
\t\t\t\tCODE_SIGN_ENTITLEMENTS = ZeroTypeiOS/ZeroTypeiOS.entitlements;
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = ZeroTypeiOS/Info.plist;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/Frameworks",
\t\t\t\t);
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = "$(BUNDLE_ID_PREFIX).ios";
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSWIFT_EMIT_LOC_STRINGS = YES;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t}};
\t\t\tname = Release;
\t\t}};
\t\t{kb_dbg_id} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbaseConfigurationReference = {config_xcconfig_id} /* Config.xcconfig */;
\t\t\tbuildSettings = {{
\t\t\t\tAPPLICATION_EXTENSION_API_ONLY = YES;
\t\t\t\tCODE_SIGN_ENTITLEMENTS = ZeroTypeKeyboard/ZeroTypeKeyboard.entitlements;
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = ZeroTypeKeyboard/Info.plist;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/Frameworks",
\t\t\t\t\t"@executable_path/../../Frameworks",
\t\t\t\t);
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = "$(BUNDLE_ID_PREFIX).ios.keyboard";
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSKIP_INSTALL = YES;
\t\t\t\tSWIFT_EMIT_LOC_STRINGS = YES;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{kb_rel_id} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbaseConfigurationReference = {config_xcconfig_id} /* Config.xcconfig */;
\t\t\tbuildSettings = {{
\t\t\t\tAPPLICATION_EXTENSION_API_ONLY = YES;
\t\t\t\tCODE_SIGN_ENTITLEMENTS = ZeroTypeKeyboard/ZeroTypeKeyboard.entitlements;
\t\t\t\tCODE_SIGN_STYLE = Automatic;
\t\t\t\tGENERATE_INFOPLIST_FILE = NO;
\t\t\t\tINFOPLIST_FILE = ZeroTypeKeyboard/Info.plist;
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/Frameworks",
\t\t\t\t\t"@executable_path/../../Frameworks",
\t\t\t\t);
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = "$(BUNDLE_ID_PREFIX).ios.keyboard";
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t\tSKIP_INSTALL = YES;
\t\t\t\tSWIFT_EMIT_LOC_STRINGS = YES;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t}};
\t\t\tname = Release;
\t\t}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
\t\t{proj_cfg_list_id} /* Build configuration list for PBXProject "ZeroTypeiOS" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{proj_dbg_id} /* Debug */,
\t\t\t\t{proj_rel_id} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{app_cfg_list_id} /* Build configuration list for PBXNativeTarget "ZeroTypeiOS" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{app_dbg_id} /* Debug */,
\t\t\t\t{app_rel_id} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{kb_cfg_list_id} /* Build configuration list for PBXNativeTarget "ZeroTypeKeyboard" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{kb_dbg_id} /* Debug */,
\t\t\t\t{kb_rel_id} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
/* End XCConfigurationList section */

/* Begin XCLocalSwiftPackageReference section */
\t\t{local_pkg_ref_id} /* XCLocalSwiftPackageReference ".." */ = {{
\t\t\tisa = XCLocalSwiftPackageReference;
\t\t\trelativePath = ..;
\t\t}};
/* End XCLocalSwiftPackageReference section */

/* Begin XCSwiftPackageProductDependency section */
\t\t{app_pkg_dep_id} /* ZeroTypeCore */ = {{
\t\t\tisa = XCSwiftPackageProductDependency;
\t\t\tpackage = {local_pkg_ref_id} /* XCLocalSwiftPackageReference ".." */;
\t\t\tproductName = ZeroTypeCore;
\t\t}};
\t\t{kb_pkg_dep_id} /* ZeroTypeCore */ = {{
\t\t\tisa = XCSwiftPackageProductDependency;
\t\t\tpackage = {local_pkg_ref_id} /* XCLocalSwiftPackageReference ".." */;
\t\t\tproductName = ZeroTypeCore;
\t\t}};
/* End XCSwiftPackageProductDependency section */

\t}};
\trootObject = {project_id} /* Project object */;
}}
"""

    scheme = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{app_target_id}"
               BuildableName = "ZeroTypeiOS.app"
               BlueprintName = "ZeroTypeiOS"
               ReferencedContainer = "container:ZeroTypeiOS.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{app_target_id}"
            BuildableName = "ZeroTypeiOS.app"
            BlueprintName = "ZeroTypeiOS"
            ReferencedContainer = "container:ZeroTypeiOS.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
</Scheme>
"""

    pbxproj_path = PROJECT_DIR / "project.pbxproj"
    scheme_path = SCHEMES_DIR / "ZeroTypeiOS.xcscheme"
    pbxproj_path.write_text(pbxproj, encoding="utf-8")
    scheme_path.write_text(scheme, encoding="utf-8")
    print(f"Generated: {pbxproj_path}")
    print(f"Generated: {scheme_path}")


if __name__ == "__main__":
    main()
