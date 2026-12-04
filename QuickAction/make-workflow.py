#!/usr/bin/env python3
"""Genera las Acciones rápidas del Finder de Cabrio en QuickAction/Workflows/{es,en}/<Nombre>.workflow
a partir de QuickAction/actions.json (única fuente de nombres, ids y tipos de entrada).

Uso: python3 QuickAction/make-workflow.py [document.wflow de plantilla]
(sin argumento usa el document.wflow ya existente de la acción «Cabrio»)."""
import plistlib, sys, uuid, os, re, json, shutil, copy

here = os.path.dirname(os.path.abspath(__file__))
out_root = os.path.join(here, "Workflows")
default_template = os.path.join(out_root, "es", "Cabrio.workflow", "Contents", "document.wflow")
template = sys.argv[1] if len(sys.argv) > 1 else default_template
template_doc = plistlib.load(open(template, "rb"))     # se lee antes de borrar nada
actions = json.load(open(os.path.join(here, "actions.json")))["actions"]

BUNDLE_ID = "com.chocolitossoft.cabrio"

def command(action_id):
    """Script del flujo. Las rutas llegan solo como argumentos ("$@") y nunca se interpolan.
    Para las acciones con id deja la petición (JSON atómico, 0600) y abre Cabrio con los archivos."""
    if action_id == "open":
        return f'/usr/bin/open -b {BUNDLE_ID} "$@"'
    assert re.fullmatch(r"[a-z]+", action_id), action_id
    return (
        'umask 077; d="$HOME/Library/Application Support/Cabrio"; /bin/mkdir -p "$d" && '
        't="$(/usr/bin/mktemp "$d/.quick-action.XXXXXX")" && '
        f'printf \'{{"action":"{action_id}","createdAt":%s,"nonce":"%s"}}\' "$(/bin/date +%s)" "$(/usr/bin/uuidgen)" > "$t" && '
        '/bin/mv -f "$t" "$d/quick-action.json"; '
        f'/usr/bin/open -b {BUNDLE_ID} "$@"'
    )

shutil.rmtree(out_root, ignore_errors=True)
for lang in ("es", "en"):
    for a in actions:
        name = a[lang]
        contents = os.path.join(out_root, lang, f"{name}.workflow", "Contents")
        os.makedirs(contents)
        doc = copy.deepcopy(template_doc)
        meta = doc["workflowMetaData"]
        for k in ("inputTypeIdentifier", "serviceInputTypeIdentifier"):
            meta[k] = "com.apple.Automator.fileSystemObject"
        action = doc["actions"][0]["action"]
        action["ActionParameters"] = {
            "COMMAND_STRING": command(a["id"]),
            "CheckedForUserDefaultShell": True, "inputMethod": 1, "shell": "/bin/zsh", "source": "",
        }
        for key in ("InputUUID", "OutputUUID", "UUID"):
            action[key] = str(uuid.uuid4()).upper()
        plistlib.dump(doc, open(os.path.join(contents, "document.wflow"), "wb"))
        info = {"NSServices": [{
            "NSBackgroundColorName": "background", "NSIconName": "NSActionTemplate",
            "NSMenuItem": {"default": name}, "NSMessage": "runWorkflowAsService",
            "NSRequiredContext": {"NSApplicationIdentifier": "com.apple.finder"},
            "NSSendFileTypes": a["types"],
        }]}
        plistlib.dump(info, open(os.path.join(contents, "Info.plist"), "wb"))
print("Acciones rápidas generadas en QuickAction/Workflows")
