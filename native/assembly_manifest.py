"""登记 Unity 托管程序集，并为回归探针配置启动方法。"""
import argparse
import json
from pathlib import Path


def register_assembly(source, destination, dll):
    filename = 'ScriptingAssemblies.json'
    assemblies = json.loads((source / filename).read_bytes())
    names, types = assemblies['names'], assemblies['types']
    if dll not in names:
        types.append(types[names.index('Assembly-CSharp.dll')])
        names.append(dll)
    (destination / filename).write_text(json.dumps(assemblies, separators=(',', ':')), encoding='utf-8')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('data', type=Path)
    parser.add_argument('probe')
    parser.add_argument('method')
    parser.add_argument('--only-hook', action='store_true', help='仅运行此探针的启动方法')
    args = parser.parse_args()
    register_assembly(args.data, args.data, args.probe + '.dll')
    path = args.data / 'RuntimeInitializeOnLoads.json'
    hooks = {'root': []} if args.only_hook else json.loads(path.read_bytes())
    hook = dict(assemblyName=args.probe, nameSpace='', className=args.probe, methodName=args.method,
                loadTypes=0, isUnityClass=False)
    if hook not in hooks['root']:
        hooks['root'].append(hook)
    path.write_text(json.dumps(hooks), encoding='utf-8')
