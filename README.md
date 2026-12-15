# AzureOS

![AzureOS](assets/wallpaper.png)

**AzureOS** é uma distribuição Linux 64-bit ultraleve com a alma do macOS e a
estética do Frutiger Aero: vidro azul, reflexos de cristal, sons de água e uma
área de trabalho desenhada para reviver PCs antigos sem abrir mão de um visual
moderno.

Baseada em **Debian 12 Bookworm (amd64)** com inspiração no antiX, a distro
roda confortavelmente em máquinas com **256 MB de RAM** e também em notebooks e
desktops atuais. O ISO é híbrido (BIOS + UEFI), inicia ao vivo e inclui um
instalador gráfico.

- Repositório: <https://github.com/uendersonisrael8-netizen/AzureOS>
- Releases e ISO: <https://github.com/uendersonisrael8-netizen/AzureOS/releases>
- Licença: MIT

## Destaques

- **Azure Liquid (design system)**: `config/azureos/azureos-theme.css` é a
  fonte única de tokens — paleta azul-profundo/branco-translúcido/ciano,
  raios 16px (janela) / 10px (cartão) / 8px (botão), espaçamentos de
  16–24px e controles de janela próprios em "gotas de cristal". Todos os
  componentes (tema GTK, apps, Openbox, Tint2, Plank, Rofi, Dunst, Picom)
  consomem esses tokens: vidro translúcido com borda interna luminosa de
  1px, sombras difusas em camadas e animações com curvas naturais.
- **Azure Glass**: Openbox, Tint2, Plank, Rofi, Dunst e Picom com tema de vidro
  azul, ícones próprios e papéis de parede em três variantes.
- **Animações estilo macOS**: Picom 12.5 compilado com backend XRender,
  zoom/fade ao abrir e fechar janelas, cantos arredondados e sombras suaves.
- **Sons de cristal**: tema de som Azure com cliques, notificações, login,
  abertura/fechamento de janelas e o efeito Turbo RAM.
- **Compatibilidade com Windows**: Wine64 + Wine32 (i386), winetricks,
  `binfmt-support`, associação MIME e `wineserver` iniciado no login. Basta dar
  duplo clique em um `.exe` ou `.msi`.
- **Leve por padrão**: zram, earlyoom, Turbo RAM manual/automático e sysctl
  ajustado para pouca memória. O compositor é **adaptativo**: acima de 1,5 GB
  de RAM usa o vidro completo com desfoque; entre 512 MB e 1,5 GB usa o perfil
  *lite* (sem blur, o efeito mais caro em GPUs antigas); abaixo de 512 MB cai
  no perfil seguro automaticamente (`picom-lite.conf`, escolhido por
  `azure-picom-start` e `azureos_core.restart_picom()`).
- **Aplicativos Azure**: Installer, Control Center, Store, Driver Manager,
  Updater, Welcome, Power Menu e Turbo RAM — todos com GTK3 ou Tkinter.
- **Atualizações**: o Azure Updater consulta o `version.json` no GitHub e
  reaplica a camada visual + pacotes Debian com um clique.

## Requisitos

| Uso | Mínimo | Recomendado |
| --- | --- | --- |
| RAM (ao vivo) | 512 MB | 1 GB |
| RAM (instalado) | 256 MB | 512 MB |
| Disco | 8 GB | 16 GB |
| CPU | x86_64 (Intel Atom ou superior) | qualquer x86_64 |
| Vídeo | VESA/framebuffer | Intel, AMD ou NVIDIA com driver livre |

O modo de compatibilidade do GRUB usa `nomodeset` para placas antigas. Para
Wi-Fi, os firmwares Intel/Realtek/Atheros/Broadcom mais comuns já estão no ISO.

## Baixar e gravar o ISO

1. Baixe `AzureOS-64bit.iso` na página de releases.
2. Confira o checksum:

   ```bash
   sha256sum -c AzureOS-64bit.iso.sha256
   ```

3. Grave em um pendrive de 4 GB ou mais:

   ```bash
   # Linux — substitua /dev/sdX pelo pendrive (CUIDADO: apaga o dispositivo)
   sudo dd if=AzureOS-64bit.iso of=/dev/sdX bs=4M status=progress oflag=sync
   ```

   No Windows, use **Rufus** (modo ISO) ou **Ventoy**. O ISO também pode ser
   iniciado em uma máquina virtual:

   ```bash
   qemu-system-x86_64 -m 1024 -cdrom AzureOS-64bit.iso -boot d
   ```

## Experimentar ao vivo

O ISO inicia no GRUB com o tema AzureOS. Escolha **Experimentar sem instalar**.
O usuário ao vivo é `azure`, com login automático no LightDM. A senha de
`sudo`/pkexec não é solicitada na mídia ao vivo; essas regras são removidas
pelo instalador.

> O modo ao vivo carrega tudo em RAM. Em máquinas com 256 MB, use a opção de
> compatibilidade e evite abrir muitos programas ao mesmo tempo.

## Instalar no disco

1. Inicie o ISO ao vivo.
2. Abra **Azure Installer** no dock, no menu do Openbox ou pelo Rofi (`Super`).
3. Escolha idioma, teclado, fuso, disco, nome do computador, usuário e senha.
4. Confirme. **O disco escolhido é apagado por completo.**

O instalador cria GPT com partição BIOS Boot (2 MB), ESP FAT32 (512 MB) e raiz
ext4 com o restante do disco, copia o sistema ao vivo, remove os componentes
exclusivos da mídia, cria o usuário, configura o LightDM sem autologin e instala
o GRUB para BIOS e UEFI.

## Instalar sobre Debian 12 existente

Em uma instalação Debian 12 (ou antiX baseada em Bookworm), com o repositório
clonado:

```bash
git clone https://github.com/uendersonisrael8-netizen/AzureOS.git
cd AzureOS
sudo bash install.sh
```

O `install.sh`:

- habilita `i386` somente para instalar `wine32:i386`;
- garante os componentes `contrib`, `non-free` e `non-free-firmware`;
- instala o conjunto de pacotes e a camada AzureOS;
- compila o Picom 12.5 (use `--skip-picom` para pular);
- ativa `systemd-binfmt` e o serviço de usuário do Wine.

Depois, reinicie a sessão.

## Compilar o ISO

O build precisa de **root** em um host Debian/Ubuntu x86_64. Ele usa
`debootstrap`, `squashfs-tools`, `xorriso`, `mtools` e GRUB; o script instala o
que estiver faltando.

```bash
sudo bash build-iso.sh
```

Saída:

- `AzureOS-64bit.iso`
- `AzureOS-64bit.iso.sha256`
- `AzureOS-64bit.iso.build-info.txt`

Variáveis úteis:

```bash
OUTPUT=/tmp/AzureOS.iso KEEP_BUILD=1 BUILD_DIR=/tmp/azureos-build \
  sudo -E bash build-iso.sh
```

O GitHub Actions compila o ISO automaticamente a cada push na `main` e publica
a release quando uma tag `v*` é enviada. O workflow está em
`.github/workflows/build-iso.yml`.

## Publicar uma atualização

O fluxo recomendado:

```bash
./publish-update.sh patch --notes "Correção no áudio e novo papel de parede."
```

O script verifica a sintaxe, atualiza o `version.json`, cria commit e tag
`vX.Y.Z`, envia para o GitHub e deixa o workflow compilar/publicar o ISO. Para
anexar um ISO já testado:

```bash
./publish-update.sh minor --iso ./AzureOS-64bit.iso
```

Também é possível ajustar a versão manualmente:

```bash
python3 tools/bump_version.py 1.1.0 --notes "Notas da versão."
python3 tools/bump_version.py patch --sha256 "$(sha256sum AzureOS-64bit.iso | cut -d' ' -f1)"
```

O Azure Updater lê `https://raw.githubusercontent.com/uendersonisrael8-netizen/AzureOS/main/version.json`.

## Aplicativos e atalhos

| Aplicativo | O que faz |
| --- | --- |
| **Azure Control Center** | Tema, papel de parede, sons, animações, Turbo automático, drivers, loja e atualizações |
| **Azure Installer** | Instalação gráfica no disco |
| **Azure Store** | Instala pacotes Debian com um clique |
| **Azure Driver Manager** | Detecta GPU, firmware e drivers recomendados |
| **Azure Updater** | Verifica e aplica atualizações do sistema e do tema |
| **Azure Welcome** | Tour inicial e dicas |
| **Turbo RAM** | Libera cache e memória não usada |
| **Azure Power Menu** | Desligar, reiniciar, suspender, bloquear e sair |

Atalhos padrão do Openbox:

| Atalho | Ação |
| --- | --- |
| `Super + Espaço` | Menu de aplicativos (Rofi) |
| `Super + Enter` | Terminal Sakura |
| `Super + E` | Gerenciador de arquivos |
| `Super + B` | Navegador |
| `Super + T` | Turbo RAM |
| `Super + C` | Control Center |
| `Super + I` | Installer |
| `Super + S` | Azure Store |
| `Super + D` | Driver Manager |
| `Super + U` | Azure Updater |
| `Super + Esc` | Menu de energia |
| `Super + L` | Bloquear a sessão |
| `Print` | Captura de tela |
| `Shift + Print` | Captura de uma área |

## Wine e programas do Windows

O AzureOS instala `wine64`, `wine32:i386`, `winetricks`, `wine-binfmt` e
`fonts-wine`. Arquivos `.exe`, `.msi` e `.bat` são associados ao Wine. O
`wineserver` sobe junto com a sessão para reduzir a latência do primeiro
programa.

```bash
winecfg          # configuração do Wine
winetricks       # componentes extras do Windows
wine programa.exe
```

Em jogos e instaladores antigos, prefira o prefixo de 32 bits:

```bash
WINEARCH=win32 WINEPREFIX=~/.wine32 wine programa.exe
```

## Estrutura do projeto

```
AzureOS/
├── assets/                 papéis de parede, logo e ícones de origem
├── config/                 temas, ícones, sons, Openbox, Tint2, Plank, Rofi,
│                           LightDM, GRUB, Plymouth, polkit, systemd, dunst
├── python/                 aplicativos GTK3/Tkinter e helpers privilegiados
├── scripts/                sessão, setup, Turbo RAM, Picom, updater, atalhos
├── tools/                  geração de assets, variantes GTK e bump de versão
├── build-iso.sh            build do ISO híbrido BIOS/UEFI
├── install.sh              instalação sobre Debian 12 existente
├── publish-update.sh       release + tag + ISO no GitHub
├── version.json            versão, canal, changelog e URL do ISO
└── .github/workflows/      build e publicação automática do ISO
```

## Personalização

- Temas: `config/themes/Azure*` e `config/openbox/rc.xml`.
- Papéis de parede: `assets/wallpaper*.png` (o tema troca via Control Center).
- Sons: `config/sounds/*.wav`; o setup cria os links de eventos do freedesktop.
- Picom: `config/picom/picom.conf` (animações) e `picom-safe.conf` (fallback).
- Dock: `config/skel/.config/plank/dock1/` e `config/plank/Azure/dock.theme`.

Depois de alterar arquivos, rode novamente:

```bash
sudo bash scripts/azure-setup.sh --system --from-repo "$PWD"
```

## Solução de problemas

**A tela fica preta ou o vídeo não inicia.** No GRUB, escolha
**Modo de compatibilidade** (`nomodeset xforcevesa`). Em notebooks muito
antigos, teste também `video=1024x768`.

**O Picom não inicia.** A sessão cai automaticamente para
`/etc/azureos/picom-safe.conf`. Verifique o log em
`~/.cache/azureos/picom.log` e o driver de vídeo com `inxi -G`.

**Wi-Fi não aparece.** Confirme o firmware com `dmesg | grep -i firmware` e
instale o pacote correspondente pelo Azure Driver Manager ou
`sudo apt install firmware-<modelo>`.

**Wine não abre o `.exe` com duplo clique.** Verifique:

```bash
update-binfmts --display wine
systemctl status systemd-binfmt
```

**Atualização falhou.** Rode o updater pelo terminal para ver o log:

```bash
pkexec azure-update-apply
```

**Pouca memória.** Ative o Turbo automático no Control Center e mantenha o zram
habilitado (`systemctl status zramswap`). Evite ambientes com efeitos pesados
em máquinas com 256 MB.

## Contribuir

1. Faça um fork e crie uma branch.
2. Rode as verificações:

   ```bash
   uv run --python 3.12 tools/validate_packages.py
   bash -n build-iso.sh install.sh publish-update.sh scripts/*
   ```

3. Teste o ISO em QEMU ou em uma máquina real.
4. Abra um pull request descrevendo a mudança e o teste realizado.

## Licença

MIT — veja [LICENSE](LICENSE). O AzureOS é um projeto independente, sem
vínculo com Apple, Microsoft ou Debian. Marcas citadas pertencem aos seus
respectivos donos.
