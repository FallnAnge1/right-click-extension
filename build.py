from pathlib import Path
import plistlib, subprocess as sp, shutil
base=Path(__file__).resolve().parent
app=base/'build/右键拓展.app'
ext=app/'Contents/PlugIns/DesktopMenu.appex'
identity='local.fallenangel.DesktopTools'
def plist(path,data):
    path.write_bytes(plistlib.dumps(data))
def bundle(path, exe, ident, extra):
    root=path/'Contents'
    (root/'MacOS').mkdir(parents=True,exist_ok=True)
    plist(root/'Info.plist',dict(CFBundleDevelopmentRegion='zh_CN',CFBundleDisplayName='右键拓展',CFBundleName='右键拓展',CFBundleExecutable=exe,CFBundleIdentifier=ident,CFBundleInfoDictionaryVersion='6.0',CFBundlePackageType='XPC!' if path==ext else 'APPL',CFBundleShortVersionString='4.2.1',CFBundleVersion='34',LSMinimumSystemVersion='13.0',**extra))
bundle(app,'DesktopTools',identity,dict(CFBundleIconFile="Desk.icns",LSUIElement=True,CFBundleURLTypes=[dict(CFBundleURLName=identity,CFBundleURLSchemes=['desktools-local'])],NSDesktopFolderUsageDescription='在桌面新建和整理你选中的文件。',NSDocumentsFolderUsageDescription='在文稿中处理你选中的文件。',NSDownloadsFolderUsageDescription='在下载目录中处理你选中的文件。'))
bundle(ext,'DesktopMenu',identity+'.Menu',dict(NSExtension=dict(NSExtensionPointIdentifier='com.apple.FinderSync',NSExtensionPrincipalClass='DesktopMenu')))
def build(path,exe,files,flags):
    sp.run(['xcrun','swiftc','-swift-version','5','-O','-target','arm64-apple-macos13.0','-framework','AppKit','-framework','FinderSync',*flags,*[str(base/'src'/f) for f in files],'-o',str(path/'Contents/MacOS'/exe)],check=True)
build(ext,'DesktopMenu',['Shared.swift','Menu.swift'],['-Xlinker','-e','-Xlinker','_NSExtensionMain','-parse-as-library'])
build(app,'DesktopTools',['Shared.swift','Operations.swift','Transfers.swift','Preferences.swift','Utilities.swift','ImageSettings.swift','Settings.swift','Rename.swift','Updates.swift','main.swift'],['-import-objc-header',str(base/'webp/Encode.h'),str(base/'webp/libwebp.a'),str(base/'webp/libsharpyuv.a')])
icons=base/'build/Desk.iconset'
icons.mkdir(exist_ok=True)
resources=app/'Contents/Resources'
resources.mkdir(exist_ok=True)
shutil.copy(base/'UpdateKey.txt',resources/'UpdateKey.txt')
for name in ['COPYING','PATENTS','AUTHORS']: shutil.copy(base/'webp'/name,resources/('WebP-'+name))
shutil.copytree(base/'src/Templates', resources/'Templates', dirs_exist_ok=True)
sp.run(['swift',str(base/'icon.swift'),str(icons)],check=True)
sp.run(['iconutil','-c','icns',str(icons),'-o',str(resources/'Desk.icns')],check=True)
ent=base/'build/extension.plist'
plist(ent,{'com.apple.security.app-sandbox':True})
sp.run(['codesign','--force','--sign','-','--entitlements',str(ent),str(ext)],check=True)
sp.run(['codesign','--force','--sign','-',str(app)],check=True)
