#!/bin/bash
# 用 Unity 提供的框架程序集编译桥接和探针。双横线前是额外程序集名，后面是源文件。
set -euo pipefail
managed=${1:?缺少 Unity Managed 目录}
output=${2:?缺少目标 DLL 路径}
shift 2
set -- mscorlib System System.Core netstandard UnityEngine.CoreModule "$@"
references=()
while (( $# )) && [[ $1 != -- ]]; do
    references+=("-reference:$managed/$1.dll")
    shift
done
if (( $# < 2 )); then
    echo "用法：$0 Managed目录 目标.dll [引用程序集名 ...] -- 源文件.cs [...]" >&2
    exit 2
fi
shift
version=$(dotnet --version)
sdk=$(dotnet --list-sdks | awk -v v="$version" '$1 == v {sub(/^.*\[/, ""); sub(/\]$/, ""); print}')
exec dotnet "$sdk/$version/Roslyn/bincore/csc.dll" -nologo -noconfig -nostdlib+ -target:library \
    -optimize+ -deterministic+ "${references[@]}" "-out:$output" "$@"
