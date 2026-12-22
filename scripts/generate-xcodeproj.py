#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Generates a deterministic, valid Darwinarium.xcodeproj (project.pbxproj + xcscheme)
so Xcode and xcodebuild on macOS can open and build Darwinarium immediately without
requiring XcodeGen to be preinstalled."""

import hashlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJ = ROOT / "Darwinarium.xcodeproj"
SCHEMES = PROJ / "xcshareddata/xcschemes"


def uid(seed: str) -> str:
    return hashlib.sha1(seed.encode("utf-8")).hexdigest()[:24].upper()


def main() -> None:
    PROJ.mkdir(parents=True, exist_ok=True)
    SCHEMES.mkdir(parents=True, exist_ok=True)

    app_sources = sorted(
        [
            p.relative_to(ROOT).as_posix()
            for p in (ROOT / "DarwinariumApp").rglob("*")
            if p.is_file() and p.suffix in {".swift", ".metal"}
        ]
    )
    app_resources = [
        "DarwinariumApp/Assets.xcassets",
    ]

    file_refs = []
    build_files = []
    source_build_ids = []
    resource_build_ids = []
    group_children = []

    for rel in app_sources:
        f_id = uid(f"fileref:{rel}")
        b_id = uid(f"buildfile:{rel}")
        ftype = "sourcecode.swift" if rel.endswith(".swift") else "sourcecode.metal"
        file_refs.append(f'\t\t{f_id} /* {Path(rel).name} */ = {{isa = PBXFileReference; lastKnownFileType = {ftype}; path = "{rel}"; sourceTree = "<group>"; }};')
        build_files.append(f'\t\t{b_id} /* {Path(rel).name} in Sources */ = {{isa = PBXBuildFile; fileRef = {f_id} /* {Path(rel).name} */; }};')
        source_build_ids.append(f'\t\t\t\t{b_id} /* {Path(rel).name} in Sources */,')
        group_children.append(f'\t\t\t\t{f_id} /* {Path(rel).name} */,')

    for rel in app_resources:
        f_id = uid(f"fileref:{rel}")
        b_id = uid(f"buildfile:{rel}")
        file_refs.append(f'\t\t{f_id} /* Assets.xcassets */ = {{isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = "{rel}"; sourceTree = "<group>"; }};')
        build_files.append(f'\t\t{b_id} /* Assets.xcassets in Resources */ = {{isa = PBXBuildFile; fileRef = {f_id} /* Assets.xcassets */; }};')
        resource_build_ids.append(f'\t\t\t\t{b_id} /* Assets.xcassets in Resources */,')
        group_children.append(f'\t\t\t\t{f_id} /* Assets.xcassets */,')

    # Info.plist & entitlements file references (not in Copy Bundle Resources)
    for rel, ftype in [
        ("DarwinariumApp/Info.plist", "text.plist.xml"),
        ("DarwinariumApp/Darwinarium.entitlements", "text.plist.entitlements"),
    ]:
        f_id = uid(f"fileref:{rel}")
        file_refs.append(f'\t\t{f_id} /* {Path(rel).name} */ = {{isa = PBXFileReference; lastKnownFileType = {ftype}; path = "{rel}"; sourceTree = "<group>"; }};')
        group_children.append(f'\t\t\t\t{f_id} /* {Path(rel).name} */,')

    # Core Swift Package product dependencies (DarwinariumCore + CDarwinariumBridge)
    pkg_ref_id = uid("pkg:DarwinariumCore")
    pkg_prod_id = uid("pkgprod:DarwinariumCore")
    pkg_build_id = uid("buildpkg:DarwinariumCore")
    cbridge_prod_id = uid("pkgprod:CDarwinariumBridge")
    cbridge_build_id = uid("buildpkg:CDarwinariumBridge")
    build_files.append(f'\t\t{pkg_build_id} /* DarwinariumCore in Frameworks */ = {{isa = PBXBuildFile; productRef = {pkg_prod_id} /* DarwinariumCore */; }};')
    build_files.append(f'\t\t{cbridge_build_id} /* CDarwinariumBridge in Frameworks */ = {{isa = PBXBuildFile; productRef = {cbridge_prod_id} /* CDarwinariumBridge */; }};')

    app_product_id = uid("product:Darwinarium.app")
    root_group_id = uid("group:root")
    products_group_id = uid("group:products")
    sources_phase_id = uid("phase:sources")
    frameworks_phase_id = uid("phase:frameworks")
    resources_phase_id = uid("phase:resources")
    target_id = uid("target:Darwinarium")
    project_id = uid("project:Darwinarium")
    proj_cfg_list_id = uid("cfglist:project")
    tgt_cfg_list_id = uid("cfglist:target")
    proj_dbg_id = uid("cfg:project:Debug")
    proj_rel_id = uid("cfg:project:Release")
    tgt_dbg_id = uid("cfg:target:Debug")
    tgt_rel_id = uid("cfg:target:Release")

    pbxproj = f"""// !$*UTF8*$!
{{
	archiveVersion = 1;
	classes = {{
	}};
	objectVersion = 56;
	objects = {{

/* Begin PBXBuildFile section */
{chr(10).join(build_files)}
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
		{app_product_id} /* Darwinarium.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = Darwinarium.app; sourceTree = BUILT_PRODUCTS_DIR; }};
{chr(10).join(file_refs)}
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
		{frameworks_phase_id} /* Frameworks */ = {{
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
				{pkg_build_id} /* DarwinariumCore in Frameworks */,
				{cbridge_build_id} /* CDarwinariumBridge in Frameworks */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
		{root_group_id} = {{
			isa = PBXGroup;
			children = (
{chr(10).join(group_children)}
				{products_group_id} /* Products */,
			);
			sourceTree = "<group>";
		}};
		{products_group_id} /* Products */ = {{
			isa = PBXGroup;
			children = (
				{app_product_id} /* Darwinarium.app */,
			);
			name = Products;
			sourceTree = "<group>";
		}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
		{target_id} /* Darwinarium */ = {{
			isa = PBXNativeTarget;
			buildConfigurationList = {tgt_cfg_list_id} /* Build configuration list for PBXNativeTarget "Darwinarium" */;
			buildPhases = (
				{sources_phase_id} /* Sources */,
				{frameworks_phase_id} /* Frameworks */,
				{resources_phase_id} /* Resources */,
			);
			buildRules = (
			);
			dependencies = (
			);
			name = Darwinarium;
			packageProductDependencies = (
				{pkg_prod_id} /* DarwinariumCore */,
				{cbridge_prod_id} /* CDarwinariumBridge */,
			);
			productName = Darwinarium;
			productReference = {app_product_id} /* Darwinarium.app */;
			productType = "com.apple.product-type.application";
		}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
		{project_id} /* Project object */ = {{
			isa = PBXProject;
			attributes = {{
				BuildIndependentTargetsInParallel = 1;
				LastSwiftUpdateCheck = 1600;
				LastUpgradeCheck = 1600;
				ORGANIZATIONNAME = DKLabs;
			}};
			buildConfigurationList = {proj_cfg_list_id} /* Build configuration list for PBXProject "Darwinarium" */;
			compatibilityVersion = "Xcode 15.0";
			developmentRegion = en;
			hasScannedForEncodings = 0;
			knownRegions = (
				en,
				"pt-BR",
				Base,
			);
			mainGroup = {root_group_id};
			packageReferences = (
				{pkg_ref_id} /* XCLocalSwiftPackageReference "DarwinariumCore" */,
			);
			productRefGroup = {products_group_id} /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				{target_id} /* Darwinarium */,
			);
		}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
		{resources_phase_id} /* Resources */ = {{
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{chr(10).join(resource_build_ids)}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
		{sources_phase_id} /* Sources */ = {{
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
{chr(10).join(source_build_ids)}
			);
			runOnlyForDeploymentPostprocessing = 0;
		}};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
		{proj_dbg_id} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				CLANG_ENABLE_OBJC_ARC = YES;
				ENABLE_STRICT_OBJC_MSGSEND = YES;
				IPHONEOS_DEPLOYMENT_TARGET = 18.0;
				MARKETING_VERSION = "0.1.0-alpha";
				CURRENT_PROJECT_VERSION = 1;
				SDKROOT = iphoneos;
				SWIFT_OPTIMIZATION_LEVEL = "-Onone";
				SWIFT_VERSION = 5.0;
			}};
			name = Debug;
		}};
		{proj_rel_id} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ALWAYS_SEARCH_USER_PATHS = NO;
				CLANG_ENABLE_MODULES = YES;
				CLANG_ENABLE_OBJC_ARC = YES;
				ENABLE_STRICT_OBJC_MSGSEND = YES;
				IPHONEOS_DEPLOYMENT_TARGET = 18.0;
				MARKETING_VERSION = "0.1.0-alpha";
				CURRENT_PROJECT_VERSION = 1;
				SDKROOT = iphoneos;
				SWIFT_COMPILATION_MODE = wholemodule;
				SWIFT_VERSION = 5.0;
			}};
			name = Release;
		}};
		{tgt_dbg_id} /* Debug */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
				ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
				CODE_SIGN_ENTITLEMENTS = DarwinariumApp/Darwinarium.entitlements;
				CODE_SIGN_STYLE = Automatic;
				GENERATE_INFOPLIST_FILE = NO;
				INFOPLIST_FILE = DarwinariumApp/Info.plist;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
				);
				PRODUCT_BUNDLE_IDENTIFIER = space.dksocial.darwinarium;
				PRODUCT_NAME = Darwinarium;
				TARGETED_DEVICE_FAMILY = "1,2";
			}};
			name = Debug;
		}};
		{tgt_rel_id} /* Release */ = {{
			isa = XCBuildConfiguration;
			buildSettings = {{
				ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;
				ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME = AccentColor;
				CODE_SIGN_ENTITLEMENTS = DarwinariumApp/Darwinarium.entitlements;
				CODE_SIGN_STYLE = Automatic;
				GENERATE_INFOPLIST_FILE = NO;
				INFOPLIST_FILE = DarwinariumApp/Info.plist;
				LD_RUNPATH_SEARCH_PATHS = (
					"$(inherited)",
					"@executable_path/Frameworks",
				);
				PRODUCT_BUNDLE_IDENTIFIER = space.dksocial.darwinarium;
				PRODUCT_NAME = Darwinarium;
				TARGETED_DEVICE_FAMILY = "1,2";
			}};
			name = Release;
		}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
		{proj_cfg_list_id} /* Build configuration list for PBXProject "Darwinarium" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{proj_dbg_id} /* Debug */,
				{proj_rel_id} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
		{tgt_cfg_list_id} /* Build configuration list for PBXNativeTarget "Darwinarium" */ = {{
			isa = XCConfigurationList;
			buildConfigurations = (
				{tgt_dbg_id} /* Debug */,
				{tgt_rel_id} /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		}};
/* End XCConfigurationList section */

/* Begin XCLocalSwiftPackageReference section */
		{pkg_ref_id} /* XCLocalSwiftPackageReference "DarwinariumCore" */ = {{
			isa = XCLocalSwiftPackageReference;
			relativePath = DarwinariumCore;
		}};
/* End XCLocalSwiftPackageReference section */

/* Begin XCSwiftPackageProductDependency section */
		{pkg_prod_id} /* DarwinariumCore */ = {{
			isa = XCSwiftPackageProductDependency;
			package = {pkg_ref_id} /* XCLocalSwiftPackageReference "DarwinariumCore" */;
			productName = DarwinariumCore;
		}};
		{cbridge_prod_id} /* CDarwinariumBridge */ = {{
			isa = XCSwiftPackageProductDependency;
			package = {pkg_ref_id} /* XCLocalSwiftPackageReference "DarwinariumCore" */;
			productName = CDarwinariumBridge;
		}};
/* End XCSwiftPackageProductDependency section */
	}};
	rootObject = {project_id} /* Project object */;
}}
"""

    (PROJ / "project.pbxproj").write_text(pbxproj, encoding="utf-8")

    xcscheme = f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1600"
   version = "1.7">
   <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "YES" buildForArchiving = "YES" buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{target_id}"
               BuildableName = "Darwinarium.app"
               BlueprintName = "Darwinarium"
               ReferencedContainer = "container:Darwinarium.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <LaunchAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" allowLocationSimulation = "YES">
      <BuildableProductRunnable runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{target_id}"
            BuildableName = "Darwinarium.app"
            BlueprintName = "Darwinarium"
            ReferencedContainer = "container:Darwinarium.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ArchiveAction buildConfiguration = "Release" revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""
    (SCHEMES / "Darwinarium.xcscheme").write_text(xcscheme, encoding="utf-8")
    print(f"[darwinarium] Generated Xcode project at {PROJ} with {len(app_sources)} Swift/Metal source files.")


if __name__ == "__main__":
    main()
