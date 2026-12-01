#!/usr/bin/env bash
set -Eeu

# Everything here exists so that a kata's test run never starts MSBuild.
#
# dotnet test restores, builds and runs in one command, and that took about two
# seconds, most of it MSBuild rather than compiling. The other csharp
# start-points already avoid it: they call csc directly with an explicit list of
# references and run the tests with the NUnit console runner. Reqnroll could not
# do the same because turning a .feature file into C# is an MSBuild task with no
# command of its own, so the generator below supplies the missing piece.
#
# Three things are prepared, all of them identical for every kata and every run:
#   1. the packages, in ~/.nuget/packages, as before
#   2. the generator, compiled once
#   3. the reference assemblies csc is pointed at
#
# After the dotnet commands have run ~/.nuget/packages contains reqnroll/,
# so it is important the current user is sandbox.

[ "$(whoami)" == sandbox ] || (>&2 echo 'User must be sandbox' ; kill -INT $$)

readonly GENERATOR_DIR="${HOME}/reqnroll_generator"
readonly REFS_DIR="${HOME}/dojo_refs"

# The installed .NET decides which framework everything here targets, so it is
# asked rather than written out. dotnet --version gives a three-part version
# and its major is what names the framework.
readonly DOTNET_MAJOR="$(dotnet --version | cut -d. -f1)"
readonly TFM="net${DOTNET_MAJOR}.0"

# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
# 1. the packages
# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
cd /tmp
dotnet new install Reqnroll.Templates.DotNet
# The template's --framework only accepts the frameworks its release lists,
# which trail new .NET majors. So the template keeps its own default and the
# installed framework is set as a property on restore and build instead,
# which takes precedence over the TargetFramework the template wrote.
dotnet new reqnroll-project --testExecutionFramework nunit --name temp
dotnet restore -p:TargetFramework="${TFM}"

# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
# 2. the reference assemblies, from a build of the project the template just
#    created. They are taken from there rather than from a copy of the
#    start-point's own csproj because that csproj pins versions, and the
#    template resolves whatever is current: asking the local package folder for
#    a pinned version it never downloaded makes restore report NU1603 and float
#    up to the version that is actually there. Building what was restored says
#    the same thing without the noise.
# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
# The template writes temp.csproj into /tmp itself rather than into a
# directory of its own, so this is already the project's folder.
cd /tmp
dotnet build --no-restore -p:TargetFramework="${TFM}"

mkdir -p "${REFS_DIR}"
cp "bin/Debug/${TFM}"/*.dll "${REFS_DIR}/"
# The kata compiles its own assembly every run, so shipping the template's
# would put a stale one beside it. An earlier attempt that shipped the kata's
# assembly had MSBuild decide the build was already done, and a green kata
# reported red.
rm -f "${REFS_DIR}/temp.dll"

# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
# 3. the feature-file generator
# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
# Found rather than named. The csproj asks for a lowest acceptable version and
# nuget resolves whatever satisfies it, so a version written here is a second
# opinion that goes stale the first time the resolved one moves.
readonly GENERATOR_PACKAGE="$(dirname "$(find "${HOME}/.nuget/packages/reqnroll.tools.msbuild.generation" \
  -path '*/build/netstandard2.0/Reqnroll.Generator.dll' | sort | tail -1)")"
readonly CSC="$(find /usr/share/dotnet/sdk -name csc.dll | head -1)"
readonly SHARED="$(ls -d /usr/share/dotnet/shared/Microsoft.NETCore.App/* | tail -1)"

mkdir -p "${GENERATOR_DIR}"
cp "${GENERATOR_PACKAGE}"/*.dll "${GENERATOR_DIR}/"

generator_refs=''
for dll in "${GENERATOR_PACKAGE}"/*.dll; do generator_refs="${generator_refs} -r:${dll}"; done
for dll in "${SHARED}"/System.*.dll "${SHARED}"/netstandard.dll; do generator_refs="${generator_refs} -r:${dll}"; done

# Compiled from inside the directory, with a relative filename. csc reads a
# leading slash as the start of an option, so an absolute source path is taken
# for a flag it does not recognise.
cp /FeatureCodeGenerator.cs "${GENERATOR_DIR}/"
cd "${GENERATOR_DIR}"
dotnet "${CSC}" \
  -nologo \
  -target:exe \
  -main:FeatureCodeGenerator \
  -out:feature_code_generator.dll \
  ${generator_refs} \
  FeatureCodeGenerator.cs
rm -f "${GENERATOR_DIR}/FeatureCodeGenerator.cs"

# Names the runtime the generator is hosted on. Without it dotnet refuses to
# start the assembly at all.
cat > "${GENERATOR_DIR}/feature_code_generator.runtimeconfig.json" <<JSON
{
  "runtimeOptions": {
    "tfm": "${TFM}",
    "framework": { "name": "Microsoft.NETCore.App", "version": "${DOTNET_MAJOR}.0.0" }
  }
}
JSON

# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
# 4. the test runner, which the other csharp start-points also use in place of
#    dotnet test.
# - - - - - - - - - - - - - - - - - - - - - - - - - - - - - -
dotnet tool install --global NUnit.ConsoleRunner.NetCore

ls -l "${GENERATOR_DIR}/feature_code_generator.dll"
echo "reference assemblies: $(ls -1 "${REFS_DIR}" | wc -l)"
