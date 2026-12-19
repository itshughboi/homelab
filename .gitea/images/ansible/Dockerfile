# The CI image of the Ansible Lint and Kyverno jobs (.gitea/workflows/ci.yaml, jobs ansible-lint and
# kyverno-check): the runner's own Ubuntu image (node for actions/checkout, python3) with ansible-lint,
# the collections of ansible/requirements.yaml and the Kyverno CLI already installed, so a run
# downloads nothing from PyPI, Galaxy or GitHub.
# Built on Athena and pushed to gitea.hughboi.cc/hughboi/ci-ansible (:latest and :<commit>) by
# ansible/playbooks/docker/ci-image (Semaphore ci-image): after a merge that changes this file or
# ansible/requirements.yaml (scripts/apply-on-merge.sh), and weekly for the base image's updates.
# Build context: the repository root (it needs ansible/requirements.yaml).
FROM docker.gitea.com/runner-images:ubuntu-latest

# renovate: datasource=pypi depName=ansible-lint
ARG ANSIBLE_LINT_VERSION=26.10.1
# --ignore-installed: the image ships Debian's python3-cryptography, which pip can't uninstall
# ("no RECORD file"); pip's newer copy goes next to it.
RUN pip install --no-cache-dir --break-system-packages --ignore-installed "ansible-lint==${ANSIBLE_LINT_VERSION}"

# The Kyverno CLI (job kyverno-check, docs/9-talos/18-Policy.md). The tarball is checked against the
# release's own checksums.txt before it is unpacked.
# renovate: datasource=github-releases depName=kyverno/kyverno
ARG KYVERNO_VERSION=v1.19.0
RUN cd /tmp \
 && base="https://github.com/kyverno/kyverno/releases/download/${KYVERNO_VERSION}" \
 && tgz="kyverno-cli_${KYVERNO_VERSION}_linux_x86_64.tar.gz" \
 && curl -fsSL --retry 5 --retry-delay 5 -o "$tgz" "$base/$tgz" \
 && curl -fsSL --retry 5 --retry-delay 5 -o checksums.txt "$base/checksums.txt" \
 && grep " ${tgz}\$" checksums.txt | sha256sum -c - \
 && tar -xzf "$tgz" -C /usr/local/bin kyverno \
 && rm -f "$tgz" checksums.txt \
 && kyverno version

# Collections where every user of the image finds them, not in a home folder.
ENV ANSIBLE_COLLECTIONS_PATH=/usr/share/ansible/collections
COPY ansible/requirements.yaml /tmp/requirements.yaml
RUN ansible-galaxy collection install -r /tmp/requirements.yaml -p /usr/share/ansible/collections \
 && rm /tmp/requirements.yaml \
 && ansible-lint --version && ansible-galaxy collection list
