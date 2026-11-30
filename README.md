# LumenOS — Debian Stable ARM64

LumenOS é um sistema console-only baseado no Debian Stable ARM64. Ele não instala desktop nem display manager, inclui Wine e prioriza compatibilidade, estabilidade e baixo overhead.

Construção

No sandbox ou em um host Debian/Ubuntu ARM64 com acesso root:

Bash


sudo apt-get update
sudo apt-get install -y debootstrap zstd
sudo ./build-lumenos-debian.sh



Os artefatos são gerados em out/. O arquivo principal é o rootfs Debian compactado.

Escopo

A imagem é um root filesystem funcional para teste em VM ARM64, container, chroot ou instalação em uma imagem de disco. O script instala o kernel ARM64, systemd mínimo, Wine, utilitários de console e um usuário tester.

Credenciais iniciais: root/lumenos e tester/lumenos. Troque-as antes de conectar o sistema à rede.

O sistema não garante um limite fixo de 1% de CPU: esse valor depende da carga e do hardware. O objetivo é baixo consumo em repouso, poucos serviços e inicialização rápida.

