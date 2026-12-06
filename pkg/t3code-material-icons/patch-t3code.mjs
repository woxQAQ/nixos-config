import fs from "node:fs";
import path from "node:path";

const mode = process.argv[2];
if (mode !== "--source" && mode !== "--node-modules") {
  console.error("Usage: patch-t3code.mjs <--source|--node-modules>");
  process.exit(1);
}

function writeReplacingLink(filePath, content) {
  try {
    fs.unlinkSync(filePath);
  } catch (error) {
    if (error?.code !== "ENOENT") throw error;
  }
  fs.writeFileSync(filePath, content, "utf8");
}

function replaceExact(filePath, target, replacement) {
  const original = fs.readFileSync(filePath, "utf8");
  const occurrences = original.split(target).length - 1;
  if (occurrences !== 1) {
    throw new Error(
      `Expected 1 occurrence in ${filePath}, found ${occurrences} for:\n${target.slice(0, 200)}`,
    );
  }
  writeReplacingLink(filePath, original.replace(target, replacement));
}

function patchSource() {
  const pierreIconsSource = `import {
  getBuiltInSpriteSheet,
  type FileTreeIconConfig,
  type FileTreeIcons,
  type RemappedIcon,
} from "@pierre/trees";
import { VIDEO_FILE_EXTENSIONS } from "@t3tools/shared/video";
import { fileIconPathForMimeType } from "@t3tools/shared/mediaPreview";

import type { ContextChipAccentKind } from "~/lib/contextChipAccents";
import materialIconManifest from "./material-icon-manifest.json";

export interface PierreIconResolution {
  name: string;
  token?: string;
  src?: string;
}

type ThemeMode = "light" | "dark";

interface MaterialIconManifest {
  defaultFile: string;
  defaultFolder: string;
  defaultFolderExpanded: string;
  fileNames: Record<string, string>;
  fileExtensions: Record<string, string>;
  folderNames: Record<string, string>;
  folderNamesExpanded: Record<string, string>;
  languageIds: Record<string, string>;
  light: {
    fileNames: Record<string, string>;
    fileExtensions: Record<string, string>;
    folderNames: Record<string, string>;
    folderNamesExpanded: Record<string, string>;
  };
}

type MaterialRemappedIcon = RemappedIcon & {
  src?: string;
  token?: string;
};

interface MaterialFileTreeIconConfig extends FileTreeIconConfig {
  byFolderName?: Record<string, MaterialRemappedIcon>;
  byFolderNameExpanded?: Record<string, MaterialRemappedIcon>;
}

const manifest = materialIconManifest as MaterialIconManifest;

const PIERRE_ICON_SPRITE_ID = "t3code-pierre-file-icon-sprite";

const T3_TREE_LOADING_SPRITE = \`
<svg xmlns="http://www.w3.org/2000/svg" width="0" height="0" aria-hidden="true">
  <!-- Lucide Loader Circle icon, ISC license. -->
  <symbol id="t3-tree-icon-loading" viewBox="0 0 24 24">
    <path fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" d="M21 12a9 9 0 1 1-6.219-8.56" />
  </symbol>
</svg>\`;

function materialIconUrl(iconId: string): string {
  const base = import.meta.env.BASE_URL || "/";
  return \`\${base.endsWith("/") ? base : \`\${base}/\`}material-icons/\${iconId}.svg\`;
}

function toMaterialEntry(iconId: string, token = iconId): PierreIconResolution {
  return {
    name: \`material-icon-\${iconId}\`,
    src: materialIconUrl(iconId),
    token,
  };
}

function mapToMaterialEntries(
  base: Record<string, string>,
  overrides?: Record<string, string>,
): Record<string, MaterialRemappedIcon> {
  const result: Record<string, MaterialRemappedIcon> = {};
  for (const [key, iconId] of Object.entries(base)) {
    result[key] = toMaterialEntry(iconId);
  }
  if (overrides) {
    for (const [key, iconId] of Object.entries(overrides)) {
      result[key] = toMaterialEntry(iconId);
    }
  }
  return result;
}

const iconConfigCache: Partial<Record<ThemeMode, MaterialFileTreeIconConfig>> = {};

export function getT3PierreIcons(theme: ThemeMode = "dark"): FileTreeIcons {
  const cached = iconConfigCache[theme];
  if (cached) return cached;

  const isLight = theme === "light";
  const videoExtensions: Record<string, string> = {};
  for (const extension of VIDEO_FILE_EXTENSIONS) {
    videoExtensions[extension.toLowerCase()] = "video";
  }

  const byFileName = mapToMaterialEntries(
    manifest.fileNames,
    isLight ? manifest.light.fileNames : undefined,
  );
  const byFileExtension = mapToMaterialEntries(
    { ...videoExtensions, ...manifest.fileExtensions },
    isLight ? manifest.light.fileExtensions : undefined,
  );
  const byFolderName = mapToMaterialEntries(
    manifest.folderNames,
    isLight ? manifest.light.folderNames : undefined,
  );
  const byFolderNameExpanded = mapToMaterialEntries(
    manifest.folderNamesExpanded,
    isLight ? manifest.light.folderNamesExpanded : undefined,
  );

  const config: MaterialFileTreeIconConfig = {
    set: "none",
    colored: false,
    spriteSheet: T3_TREE_LOADING_SPRITE,
    remap: {
      "file-tree-icon-file": toMaterialEntry(manifest.defaultFile, "default"),
      "file-tree-icon-folder": toMaterialEntry(manifest.defaultFolder, "folder"),
      "file-tree-icon-folder-open": toMaterialEntry(manifest.defaultFolderExpanded, "folder"),
    },
    byFileName,
    byFileExtension,
    byFolderName,
    byFolderNameExpanded,
  };

  iconConfigCache[theme] = config;
  return config;
}

export const T3_PIERRE_ICONS: FileTreeIcons = getT3PierreIcons("dark");

const LANGUAGE_EXTENSION_ALIASES: Record<string, string> = {
  bash: "sh",
  csharp: "cs",
  elixir: "ex",
  haskell: "hs",
  javascript: "js",
  jsx: "jsx",
  kotlin: "kt",
  markdown: "md",
  mdx: "mdx",
  nix: "nix",
  nu: "nu",
  nuon: "nuon",
  nushell: "nu",
  plaintext: "txt",
  powershell: "ps1",
  python: "py",
  ruby: "rb",
  rust: "rs",
  shell: "sh",
  shellscript: "sh",
  swift: "swift",
  typescript: "ts",
  tsx: "tsx",
  yaml: "yml",
};

export function basenameOfPath(pathValue: string): string {
  const slashIndex = pathValue.lastIndexOf("/");
  return slashIndex === -1 ? pathValue : pathValue.slice(slashIndex + 1);
}

const LANGUAGE_FILE_NAMES: Record<string, string> = {
  dockerfile: "Dockerfile",
};

export function syntheticFileNameForLanguageId(languageId: string): string {
  const normalized = languageId.toLowerCase();
  return (
    LANGUAGE_FILE_NAMES[normalized] ??
    \`file.\${LANGUAGE_EXTENSION_ALIASES[normalized] ?? normalized}\`
  );
}

function extensionCandidates(fileName: string): string[] {
  const segments = fileName.toLowerCase().split(".");
  const candidates: string[] = [];
  for (let index = 1; index < segments.length; index += 1) {
    candidates.push(segments.slice(index).join("."));
  }
  return candidates;
}

function resolveMaterialFileIcon(
  pathValue: string,
  theme: ThemeMode,
): PierreIconResolution {
  const fileName = basenameOfPath(pathValue);
  const lower = fileName.toLowerCase();
  const isLight = theme === "light";

  const byName = (isLight ? manifest.light.fileNames[lower] : undefined) ?? manifest.fileNames[lower];
  if (byName) return toMaterialEntry(byName);

  for (const ext of extensionCandidates(fileName)) {
    const byExt =
      (isLight ? manifest.light.fileExtensions[ext] : undefined) ??
      manifest.fileExtensions[ext] ??
      (VIDEO_FILE_EXTENSIONS.includes(ext as (typeof VIDEO_FILE_EXTENSIONS)[number])
        ? "video"
        : undefined);
    if (byExt) return toMaterialEntry(byExt);
  }

  return toMaterialEntry(manifest.defaultFile, "default");
}

function resolveMaterialFolderIcon(
  pathValue: string,
  theme: ThemeMode,
  expanded: boolean,
): PierreIconResolution {
  const trimmed = pathValue.replace(/\\/+$/, "");
  const folderName = basenameOfPath(trimmed).toLowerCase();
  const isLight = theme === "light";

  if (expanded) {
    const iconId =
      (isLight ? manifest.light.folderNamesExpanded[folderName] : undefined) ??
      manifest.folderNamesExpanded[folderName] ??
      (isLight ? manifest.light.folderNames[folderName] : undefined) ??
      manifest.folderNames[folderName] ??
      manifest.defaultFolderExpanded;
    return toMaterialEntry(iconId);
  }

  const iconId =
    (isLight ? manifest.light.folderNames[folderName] : undefined) ??
    manifest.folderNames[folderName] ??
    manifest.defaultFolder;
  return toMaterialEntry(iconId);
}

export function resolvePierreIconForEntry(
  pathValue: string,
  kind: "file" | "directory",
  mimeType?: string,
  theme: ThemeMode = "dark",
  expanded = false,
): PierreIconResolution | null {
  if (kind === "directory") {
    return resolveMaterialFolderIcon(pathValue, theme, expanded);
  }
  const icon = resolveMaterialFileIcon(pathValue, theme);
  if (icon.token === "default" && mimeType) {
    return resolveMaterialFileIcon(fileIconPathForMimeType(pathValue, mimeType), theme);
  }
  return icon;
}

const DOCUMENT_CHIP_KINDS_BY_EXT: Readonly<Record<string, ContextChipAccentKind>> = {
  pdf: "doc-pdf",
  doc: "doc-word",
  docx: "doc-word",
  odt: "doc-word",
  rtf: "doc-word",
  xls: "doc-spreadsheet",
  xlsx: "doc-spreadsheet",
  ods: "doc-spreadsheet",
  csv: "doc-spreadsheet",
  tsv: "doc-spreadsheet",
  ppt: "doc-slides",
  pptx: "doc-slides",
  odp: "doc-slides",
  epub: "doc-epub",
};

export function documentChipKindForFileName(fileName: string) {
  const base = basenameOfPath(fileName);
  const dotIndex = base.lastIndexOf(".");
  if (dotIndex === -1) return undefined;
  return DOCUMENT_CHIP_KINDS_BY_EXT[base.slice(dotIndex + 1).toLowerCase()];
}

export function hasSpecificPierreIconForFileName(fileName: string): boolean {
  return resolvePierreIconForEntry(fileName, "file")?.token !== "default";
}

export function ensurePierreIconSprite(): void {
  if (
    typeof document === "undefined" ||
    !document.body ||
    document.getElementById(PIERRE_ICON_SPRITE_ID)
  )
    return;
  const container = document.createElement("div");
  container.id = PIERRE_ICON_SPRITE_ID;
  container.setAttribute("aria-hidden", "true");
  container.style.position = "absolute";
  container.style.width = "0";
  container.style.height = "0";
  container.style.overflow = "hidden";
  container.style.pointerEvents = "none";
  container.innerHTML = \`\${getBuiltInSpriteSheet("minimal")}\${T3_TREE_LOADING_SPRITE}\`;
  document.body.prepend(container);
}
`;
  writeReplacingLink("apps/web/src/pierre-icons.ts", pierreIconsSource);

  replaceExact(
    "apps/web/src/components/chat/PierreEntryIcon.tsx",
    `  const icon = resolvePierreIconForEntry(props.pathValue, props.kind, props.mimeType);

  if (!icon) {
    return props.kind === "directory" ? (
      <FolderIcon className={cn("size-4 text-icon-muted", props.className)} />
    ) : (
      <FileIcon className={cn("size-4 text-icon-muted", props.className)} />
    );
  }

  const colors = ICON_COLORS[icon.token ?? "default"] ?? ICON_COLORS.default;`,
    `  const icon = resolvePierreIconForEntry(props.pathValue, props.kind, props.mimeType, props.theme);

  if (!icon) {
    return props.kind === "directory" ? (
      <FolderIcon className={cn("size-4 text-icon-muted", props.className)} />
    ) : (
      <FileIcon className={cn("size-4 text-icon-muted", props.className)} />
    );
  }

  if (icon.src) {
    return (
      <img
        src={icon.src}
        alt=""
        aria-hidden="true"
        draggable={false}
        data-pierre-icon={icon.name}
        data-icon-token={icon.token}
        className={cn("size-4 shrink-0 select-none", props.className)}
      />
    );
  }

  const colors = ICON_COLORS[icon.token ?? "default"] ?? ICON_COLORS.default;`,
  );

  replaceExact(
    "apps/web/src/pierre-tree-theme.ts",
    `  svg[data-icon-name='t3-tree-icon-loading'] { opacity: 0.6; }`,
    `  [data-item-section='folder-icon'] {
    width: var(--trees-icon-width);
    flex-shrink: 0;
    display: flex;
    align-items: center;
    justify-content: center;
  }
  [data-item-git-status='ignored'] > [data-item-section='folder-icon'] { opacity: 0.5; }
  svg[data-icon-name='t3-tree-icon-loading'] { opacity: 0.6; }`,
  );

  replaceExact(
    "apps/web/src/components/files/FileBrowserPanel.tsx",
    `import { T3_PIERRE_ICONS } from "~/pierre-icons";`,
    `import { getT3PierreIcons } from "~/pierre-icons";`,
  );

  replaceExact(
    "apps/web/src/components/files/FileBrowserPanel.tsx",
    `    icons: T3_PIERRE_ICONS,`,
    `    icons: getT3PierreIcons(resolvedTheme),`,
  );

  replaceExact(
    "apps/web/src/components/files/FileBrowserPanel.tsx",
    `  useEffect(() => {
    if (loadingDirectoriesRef.current === loadingDirectories) return;
    loadingDirectoriesRef.current = loadingDirectories;
    model.setComposition(model.getComposition());
  }, [loadingDirectories, model]);`,
    `  useEffect(() => {
    model.setIcons(getT3PierreIcons(resolvedTheme));
  }, [model, resolvedTheme]);
  useEffect(() => {
    if (loadingDirectoriesRef.current === loadingDirectories) return;
    loadingDirectoriesRef.current = loadingDirectories;
    model.setComposition(model.getComposition());
  }, [loadingDirectories, model]);`,
  );

  replaceExact(
    "apps/web/src/components/diffs/diffFileTree.logic.ts",
    `import { basenameOfPath, resolvePierreIconForEntry, T3_PIERRE_ICONS } from "~/pierre-icons";`,
    `import { basenameOfPath, getT3PierreIcons, resolvePierreIconForEntry } from "~/pierre-icons";`,
  );

  replaceExact(
    "apps/web/src/components/diffs/diffFileTree.logic.ts",
    `export function diffFileTreeModel(paths: ReadonlyArray<string>) {
  const directories = new Set(collectDirectoryPaths(paths));
  // Icon overrides match basenames case-insensitively, so aliases must also avoid
  // real names in other directories, including names that already contain the suffix.
  const occupiedNames = new Set(paths.flatMap((path) => path.toLowerCase().split("/")));
  const selectionByModelPath = new Map<string, string>();
  const modelBySelectionPath = new Map<string, string>();
  const byFileName: FileTreeIconConfig["byFileName"] = { ...T3_PIERRE_ICONS.byFileName };
  const modelPaths = paths.map((path) => {
    if (!directories.has(\`\${path}/\`)) return path;
    let modelPath = path;
    do {
      modelPath += "\\u200b";
    } while (occupiedNames.has(basenameOfPath(modelPath).toLowerCase()));
    occupiedNames.add(basenameOfPath(modelPath).toLowerCase());
    selectionByModelPath.set(modelPath, path);
    modelBySelectionPath.set(path, modelPath);
    const icon = resolvePierreIconForEntry(path, "file");
    if (icon !== null) byFileName[basenameOfPath(modelPath)] = icon;
    return modelPath;
  });
  return {
    paths: modelBySelectionPath.size === 0 ? paths : modelPaths,
    selectionPath: (modelPath: string) => selectionByModelPath.get(modelPath) ?? modelPath,
    modelPath: (path: string) => modelBySelectionPath.get(path) ?? path,
    icons: modelBySelectionPath.size === 0 ? T3_PIERRE_ICONS : { ...T3_PIERRE_ICONS, byFileName },
  };
}`,
    `export function diffFileTreeModel(
  paths: ReadonlyArray<string>,
  theme: "light" | "dark" = "dark",
) {
  const baseIcons = getT3PierreIcons(theme) as FileTreeIconConfig;
  const directories = new Set(collectDirectoryPaths(paths));
  // Icon overrides match basenames case-insensitively, so aliases must also avoid
  // real names in other directories, including names that already contain the suffix.
  const occupiedNames = new Set(paths.flatMap((path) => path.toLowerCase().split("/")));
  const selectionByModelPath = new Map<string, string>();
  const modelBySelectionPath = new Map<string, string>();
  const byFileName: FileTreeIconConfig["byFileName"] = { ...baseIcons.byFileName };
  const modelPaths = paths.map((path) => {
    if (!directories.has(\`\${path}/\`)) return path;
    let modelPath = path;
    do {
      modelPath += "\\u200b";
    } while (occupiedNames.has(basenameOfPath(modelPath).toLowerCase()));
    occupiedNames.add(basenameOfPath(modelPath).toLowerCase());
    selectionByModelPath.set(modelPath, path);
    modelBySelectionPath.set(path, modelPath);
    const icon = resolvePierreIconForEntry(path, "file", undefined, theme);
    if (icon !== null) byFileName[basenameOfPath(modelPath)] = icon;
    return modelPath;
  });
  return {
    paths: modelBySelectionPath.size === 0 ? paths : modelPaths,
    selectionPath: (modelPath: string) => selectionByModelPath.get(modelPath) ?? modelPath,
    modelPath: (path: string) => modelBySelectionPath.get(path) ?? path,
    icons: modelBySelectionPath.size === 0 ? baseIcons : { ...baseIcons, byFileName },
  };
}`,
  );

  replaceExact(
    "apps/web/src/components/diffs/DiffFileTree.tsx",
    `  const presented = diffFileTreeModel(paths);`,
    `  const presented = diffFileTreeModel(paths, resolvedTheme);`,
  );

  console.log("Patched T3 Code web sources for Material Design file & folder icons.");
}

function findPierreTreesDirs() {
  const found = new Set();
  const pnpmDir = path.join("node_modules", ".pnpm");
  if (fs.existsSync(pnpmDir)) {
    for (const entry of fs.readdirSync(pnpmDir)) {
      if (!entry.startsWith("@pierre+trees@")) continue;
      const candidate = path.join(pnpmDir, entry, "node_modules", "@pierre", "trees");
      if (fs.existsSync(path.join(candidate, "dist", "render", "FileTreeView.js"))) {
        found.add(fs.realpathSync(candidate));
      }
    }
  }
  const direct = path.join("apps", "web", "node_modules", "@pierre", "trees");
  if (fs.existsSync(path.join(direct, "dist", "render", "FileTreeView.js"))) {
    found.add(fs.realpathSync(direct));
  }
  return [...found];
}

function patchNodeModules() {
  const dirs = findPierreTreesDirs();
  if (dirs.length === 0) {
    throw new Error("Could not find installed @pierre/trees under node_modules");
  }

  for (const dir of dirs) {
    replaceExact(
      path.join(dir, "dist", "components", "Icon.js"),
      `function Icon({ name, remappedFrom, token, width: propWidth, height: propHeight, viewBox: propViewBox, label, alignCapitals = false }) {
	"use no memo";
	const href = \`#\${name.replace(/^#/, "")}\`;
	const { width: iconWidth, height: iconHeight, viewBox: overrideViewBox } = ICON_SIZE_OVERRIDES[name] ?? {
		width: DEFAULT_WIDTH,
		height: DEFAULT_HEIGHT
	};
	const width = propWidth ?? iconWidth;
	const height = propHeight ?? iconHeight;
	const viewBox = propViewBox ?? overrideViewBox ?? \`0 0 \${iconWidth} \${iconHeight}\`;
	return /* @__PURE__ */ jsx("svg", {`,
      `function Icon({ name, src, remappedFrom, token, width: propWidth, height: propHeight, viewBox: propViewBox, label, alignCapitals = false }) {
	"use no memo";
	const href = \`#\${name.replace(/^#/, "")}\`;
	const { width: iconWidth, height: iconHeight, viewBox: overrideViewBox } = ICON_SIZE_OVERRIDES[name] ?? {
		width: DEFAULT_WIDTH,
		height: DEFAULT_HEIGHT
	};
	const width = propWidth ?? iconWidth;
	const height = propHeight ?? iconHeight;
	if (src != null) {
		return /* @__PURE__ */ jsx("img", {
			src,
			alt: label ?? "",
			draggable: false,
			"data-icon-name": remappedFrom ?? name,
			"data-icon-token": token,
			...label != null ? { role: "img" } : { "aria-hidden": true },
			width,
			height,
			style: {
				width: \`\${width}px\`,
				height: \`\${height}px\`,
				flexShrink: 0,
				display: "block"
			}
		});
	}
	const viewBox = propViewBox ?? overrideViewBox ?? \`0 0 \${iconWidth} \${iconHeight}\`;
	return /* @__PURE__ */ jsx("svg", {`,
    );

    replaceExact(
      path.join(dir, "dist", "render", "iconResolver.js"),
      `const getBaseFileName = (path) => {
	return path.split("/").at(-1) ?? path;
};`,
      `const getBaseFileName = (path) => {
	return path.split("/").at(-1) ?? path;
};
const getBaseFolderName = (path) => {
	const trimmed = path.replace(/\\/+$/, "");
	return trimmed.split("/").at(-1) ?? trimmed;
};`,
    );

    replaceExact(
      path.join(dir, "dist", "render", "iconResolver.js"),
      `	const iconByFileNameContains = Object.entries(normalizedIcons.byFileNameContains ?? {}).map(([needle, icon]) => [needle.toLowerCase(), icon]);
	const resolveIcon = (name, filePath) => {`,
      `	const iconByFileNameContains = Object.entries(normalizedIcons.byFileNameContains ?? {}).map(([needle, icon]) => [needle.toLowerCase(), icon]);
	const iconByFolderName = /* @__PURE__ */ new Map();
	for (const [folderName, icon] of Object.entries(normalizedIcons.byFolderName ?? {})) iconByFolderName.set(folderName.toLowerCase(), icon);
	const iconByFolderNameExpanded = /* @__PURE__ */ new Map();
	for (const [folderName, icon] of Object.entries(normalizedIcons.byFolderNameExpanded ?? {})) iconByFolderNameExpanded.set(folderName.toLowerCase(), icon);
	const resolveIcon = (name, filePath) => {
		if ((name === "file-tree-icon-folder" || name === "file-tree-icon-folder-open") && filePath != null) {
			const lowerFolderName = getBaseFolderName(filePath).toLowerCase();
			const folderEntry = name === "file-tree-icon-folder-open"
				? iconByFolderNameExpanded.get(lowerFolderName) ?? iconByFolderName.get(lowerFolderName)
				: iconByFolderName.get(lowerFolderName);
			if (folderEntry != null) return remapEntryToIcon(folderEntry, name);
		}`,
    );

    replaceExact(
      path.join(dir, "dist", "render", "FileTreeView.js"),
      `		/* @__PURE__ */ jsx("div", {
			"data-item-section": "icon",
			children: row.kind === "directory" ? /* @__PURE__ */ jsx(Icon, { ...resolveIcon("file-tree-icon-chevron") }) : /* @__PURE__ */ jsx(Icon, { ...resolveIcon("file-tree-icon-file", targetPath) })
		}),`,
      `		/* @__PURE__ */ jsx("div", {
			"data-item-section": "icon",
			children: row.kind === "directory" ? /* @__PURE__ */ jsx(Icon, { ...resolveIcon("file-tree-icon-chevron") }) : /* @__PURE__ */ jsx(Icon, { ...resolveIcon("file-tree-icon-file", targetPath) })
		}),
		row.kind === "directory" ? /* @__PURE__ */ jsx("div", {
			"data-item-section": "folder-icon",
			children: /* @__PURE__ */ jsx(Icon, { ...resolveIcon(row.isExpanded ? "file-tree-icon-folder-open" : "file-tree-icon-folder", targetPath) })
		}) : null,`,
    );

    const iconConfigDts = path.join(dir, "dist", "iconConfig.d.ts");
    if (fs.existsSync(iconConfigDts)) {
      replaceExact(
        iconConfigDts,
        `type RemappedIcon = string | {
  name: string;
  width?: number;
  height?: number;
  viewBox?: string;
};`,
        `type RemappedIcon = string | {
  name: string;
  src?: string;
  token?: string;
  width?: number;
  height?: number;
  viewBox?: string;
};`,
      );
      replaceExact(
        iconConfigDts,
        `  byFileNameContains?: Record<string, RemappedIcon>;
}`,
        `  byFileNameContains?: Record<string, RemappedIcon>;
  byFolderName?: Record<string, RemappedIcon>;
  byFolderNameExpanded?: Record<string, RemappedIcon>;
}`,
      );
    }

    console.log(`Patched @pierre/trees at ${dir}`);
  }
}

if (mode === "--source") {
  patchSource();
} else {
  patchNodeModules();
}
