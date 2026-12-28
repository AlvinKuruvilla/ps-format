# PowerShell with the modules the tests need, for a machine without PowerShell:
#
#   docker build -t ps-format-tests tests
#   docker run --rm --init --network none -v "$PWD:/repo:ro" ps-format-tests
FROM mcr.microsoft.com/powershell:7.5-ubuntu-24.04
RUN pwsh -NoProfile -Command "\$ErrorActionPreference = 'Stop'; \
    Install-Module PSScriptAnalyzer -RequiredVersion 1.25.0 -Force; \
    Install-Module Pester -RequiredVersion 6.3.0 -Force -SkipPublisherCheck"
WORKDIR /repo
CMD ["pwsh", "-NoProfile", "-Command", "Invoke-Pester tests -Output Detailed -CI"]
