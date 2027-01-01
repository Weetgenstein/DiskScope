"""Synchronize Swift bilingual fallback strings with the Xcode String Catalog."""
from pathlib import Path
import json,re,os
os.chdir(Path(__file__).resolve().parents[1])
strings={}
for file in sorted(Path("DiskScope").rglob("*.swift")):
    for m in re.finditer(r'\bL\(\s*("(?:\\.|[^"\\])*")\s*,\s*("(?:\\.|[^"\\])*")\s*\)',file.read_text()):
        en,zh=map(json.loads,m.groups())
        if en in strings and strings[en]!=zh:raise ValueError((file,en,zh,strings[en]))
        strings[en]=zh
data={k:{"extractionState":"manual","localizations":{loc:{"stringUnit":{"state":"translated","value":value}} for loc,value in [("en",k),("zh-Hans",v)]}} for k,v in sorted(strings.items())}
Path("DiskScope/Localization/Localizable.xcstrings").write_text(json.dumps(dict(sourceLanguage="en",strings=data,version="1.0"),ensure_ascii=False,indent=2)+"\n")
print(len(strings),"catalog keys")
