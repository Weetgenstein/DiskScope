"""Select a single Apple Development team. Never create, import or trust certificates."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import subprocess
import ssl
import sys

os.chdir(Path(__file__).resolve().parents[1])
file = Path("Config/LocalTeam.xcconfig")

def command(args, data=None):
    return subprocess.run(args, input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False).stdout

def available():
    identities=command(["/usr/bin/security","find-identity","-v","-p","codesigning"]).decode()
    valid=set(re.findall(r'([0-9A-F]{40}) "Apple Development:',identities))
    if not valid:return {}
    certs=command(["/usr/bin/security","find-certificate","-a","-p","-c","Apple Development:"]).decode()
    teams={}
    for cert in re.findall(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----",certs,re.S):
        key=hashlib.sha1(ssl.PEM_cert_to_DER_cert(cert)).hexdigest().upper()
        if key not in valid:continue
        subject=command(["/usr/bin/openssl","x509","-noout","-subject","-nameopt","RFC2253"],cert.encode()).decode()
        match=re.search(r"(?:^|,|\s)OU=([A-Z0-9]{10})(?:,|$)",subject)
        if match:teams.setdefault(match[1],[]).append(key)
    return teams

def main():
    args=argparse.ArgumentParser()
    args.add_argument("--team")
    args.add_argument("--check",action="store_true")
    opts=args.parse_args()
    teams=available()
    selected=None
    if file.is_file():
        saved=re.search(r"^DEVELOPMENT_TEAM\s*=\s*([A-Z0-9]{10})\s*$",file.read_text(),re.M)
        if not saved:sys.exit("Invalid Config/LocalTeam.xcconfig. Check the existing team setting.")
        selected=saved[1]
    if opts.team:selected=opts.team
    if not teams:
        sys.exit("No valid Apple Development identity. Xcode > Settings > Apple Accounts > Team > Manage Certificates > + > Apple Development.")
    if not selected and len(teams)==1:selected=next(iter(teams))
    if selected not in teams:
        sys.exit("No matching single development team. Choose explicitly with Scripts/signing.py --team TEAMID from: "+", ".join(teams))
    if not opts.check and (not file.exists() or opts.team):
        file.write_text("// Machine-local choice. No keys, passwords or certificates.\nDEVELOPMENT_TEAM = "+selected+"\n")
    print(selected)

if __name__=="__main__":main()
