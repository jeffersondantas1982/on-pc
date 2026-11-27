# 🖥️ On-PC Monitor — Monitoramento e Gerenciamento Corporativo de Computadores em Tempo Real

> **Desenvolvedor:** **Jefferson Carvalho Dantas**  
> **Repositório Oficial:** [github.com/jeffersondantas1982/on-pc](https://github.com/jeffersondantas1982/on-pc)

![Windows 7 a 11](https://img.shields.io/badge/Windows-7%20%7C%208%20%7C%2010%20%7C%2011%20%7C%20Server-0078D6?style=for-the-badge&logo=windows&logoColor=white)
![Node.js](https://img.shields.io/badge/Node.js-Express%20%2B%20Socket.io-339933?style=for-the-badge&logo=nodedotjs&logoColor=white)
![SQLite WAL](https://img.shields.io/badge/SQLite-WAL%20High%20Performance-003B57?style=for-the-badge&logo=sqlite&logoColor=white)
![PowerShell & WMI](https://img.shields.io/badge/Agente-100%25%20Nativo%20Windows%20(WMI%20%2B%20Win32)-5391FE?style=for-the-badge&logo=powershell&logoColor=white)

O **On-PC Monitor** é uma plataforma corporativa completa, ultra-leve e em tempo real para **monitorar, descobrir, ligar remotamente (Wake-on-LAN), reiniciar, desligar, implantar agentes em massa e padronizar o papel de parede** de dezenas ou centenas de computadores Windows em uma rede local (LAN), incluindo um **Modo TV / Totem** dedicado para NOC, CPD e centros de suporte de TI.

---

## 🛡️ Por Que a Arquitetura 100% Nativa do Windows Faz Toda a Diferença?

Um dos maiores diferenciais técnicos do **On-PC Monitor** é que o seu agente **não instala nenhum software de terceiros, runtime pesado, biblioteca externa ou driver nos computadores clientes**. Todo o funcionamento do agente e da automação remota foi projetado sobre os **próprios recursos nativos presentes em qualquer instalação padrão do Microsoft Windows (desde o Windows 7 SP1 até o Windows 11 e Windows Server)**:

### 1. Zero Dependências Externas e Compatibilidade Universal (Windows 7 ao 11)
* **Windows 7 SP1 (32 e 64 bits) até Windows 11:** Enquanto ferramentas modernas exigem `.NET 6/8` ou `PowerShell 7`, o On-PC utiliza **PowerShell 2.0+ nativo**, **.NET Framework 2.0/3.5/4.0 embarcado no próprio Windows** e consultas diretas ao **WMI (Windows Management Instrumentation)**.
* **Agente Dedicado para Windows 7 (`agent-win7.ps1` / `OnPcAgent-Win7.exe`):** Inclui serializador e desserializador JSON próprios para PowerShell 2.0 (`System.Web.Extensions` / fallback manual), suporte explícito a protocolos TLS (`TLS 1.0 / 1.1 / 1.2`) e bypass automático de proxy corporativo para tráfego local.

### 2. Consumo Mínimo de Hardware e Sem Falsos Positivos
* Por utilizar o motor nativo do sistema operacional (`ServiceBase`, `Get-WmiObject`, `System.Net.WebClient`, `System.Net.Sockets.UdpClient`), o serviço consome **menos de 15 MB de RAM** e praticamente **0% de CPU**, rodando de forma totalmente invisível na conta `NT AUTHORITY\SYSTEM`.
* Configura automaticamente as exclusões no **Windows Defender** (`Add-MpPreference`) nas máquinas Windows 10/11 para evitar bloqueios em scripts administrativos legítimos.

### 3. Recursos Nativos do Windows Utilizados pelo Sistema

| Recurso Nativo do Windows | Onde é Utilizado no On-PC | Função que Desempenha |
| :--- | :--- | :--- |
| **WMI (`Win32_Processor`, `Win32_OperatingSystem`, `Win32_LogicalDisk`)** | Agente (`agent.ps1` / `agent-win7.ps1`) | Coleta precisa de uso de CPU (%), Memória RAM total/livre (%), uso e espaço livre do Disco `C:`, versão do SO e cálculo exato de Uptime (`LastBootUpTime`). |
| **WMI (`Win32_ComputerSystem`, `Win32_NetworkAdapterConfiguration`)** | Agente | Identificação do usuário logado na sessão interativa, endereço IPv4 ativo, máscara de sub-rede e endereço físico MAC da placa de rede. |
| **WMI (`MSAcpi_ThermalZoneTemperature` em `root/wmi`)** | Agente | Leitura de temperatura da placa-mãe/CPU via sensores ACPI nativos do hardware (quando expostos pela BIOS). |
| **Serviço Nativo do Windows (`System.ServiceProcess.ServiceBase` + `sc.exe`)** | `OnPcService.cs` / `OnPcAgent.exe` / `deployer.js` | Executa o agente como serviço real do Windows (`OnPcAgent`) com início automático no boot (`start= auto`), antes mesmo de qualquer usuário fazer login, com watchdog de auto-recuperação. |
| **Agendador de Tarefas (`schtasks.exe`) + Pasta `Startup`** | Instaladores `.bat` e `.ps1` | Dupla camada de redundância (`OnPcAgentTask` em `ONSTART` como `SYSTEM` + script em `ProgramData\...\Startup`) garantindo que o agente nunca deixe de iniciar. |
| **Win32 API (`user32.dll` -> `SystemParametersInfo` + `rundll32.exe`)** | Agente (compilado em memória via `Add-Type`) | Troca imediata do Papel de Parede Corporativo na tela do usuário logado sem precisar fazer logoff ou reiniciar, combinada com gravação em `HKCU`, `HKEY_USERS` e `PersonalizationCSP` (`HKLM`). |
| **Registro do Windows (`HKLM\...\Control\Class\{4D36E972-...}` + `Power`)** | Agente | Ativação profunda de **Wake-on-LAN** diretamente nas propriedades do driver da placa de rede (`*WakeOnMagicPacket`, `EnablePME`, `PnPCapabilities`) e desativação do Fast Startup (`HiberbootEnabled=0`), que em muitos PCs bloqueia o WoL. |
| **Cmdlets Nativos de Rede (`Get-NetAdapterAdvancedProperty`, `Enable-NetAdapterPowerManagement`)** | Agente (Windows 10/11) | Ativa opções avançadas de Wake-on-LAN na placa física independentemente do idioma do driver (Português ou Inglês). |
| **Compartilhamento Administrativo SMB (`\\IP\C$`, `\\IP\IPC$`, `net use`) + `sc.exe \\IP`** | `server/deployer.js` | **Instalação Remota Zero-Touch** direto pelo navegador: o servidor conecta no micro alvo via SMB, copia os binários para `C:\OnPcAgent` e cria/inicia o serviço remotamente via RPC/SCM sem precisar ir até a máquina. |
| **Utilitários de Rede do Windows (`ping.exe`, `arp.exe -a`, `nbtstat.exe -A`)** | `server/scanner.js` | Varredura híbrida de rede que descobre computadores ativos por ICMP, portas TCP (`445` SMB / `135` RPC), tabela ARP do sistema e resolução de nome NetBIOS/DNS reverso. |
| **Firewall Avançado (`netsh advfirewall firewall`)** | Servidor e Agente | Criação automática das regras de entrada TCP/UDP necessárias para o painel e para a descoberta automática na rede. |
| **Desligamento/Reinício Nativo (`shutdown.exe /r /s /m \\IP`)** | Servidor e Agente | Acionamento duplo: via fila de comandos no Heartbeat HTTP (atravessa qualquer firewall local) e via RPC direto (`shutdown.exe /m`). |

---

## ✨ Lista Completa de Funcionalidades

### 📊 1. Monitoramento em Tempo Real (Painel Web)
* **Status Instantâneo (🟢 Ligado / 🔴 Desligado):** Os agentes enviam um *heartbeat* a cada **15 segundos**. Caso um computador pare de responder por **45 segundos**, o monitor ([server/monitor.js](file:///c:/Users/Administrador/Desktop/On-pc/server/monitor.js)) marca a máquina como **Desligada** e notifica todos os painéis abertos via **WebSockets (Socket.io)**.
* **Métricas Completas por Máquina:**
  * Nome amigável editável, Hostname real, Setor/Departamento e Anotações;
  * Endereço IPv4 e Endereço Físico MAC;
  * Usuário logado no Windows e versão completa do Sistema Operacional;
  * Barras de progresso de **CPU (%)**, **Memória RAM (%)** e **Disco C: (% e GB livres/totais)**;
  * **Temperatura (°C)** (quando suportado pelo sensor ACPI) e **Tempo Ligado (Uptime)**;
  * Indicador de sincronização do Papel de Parede Corporativo.
* **Modos de Visualização, Filtros e Busca:**
  * Alternância entre visualização em **Cards (Grade)** e **Tabela Detalhada**;
  * Filtro rápido por **Todos**, **Ligados (🟢)**, **Desligados (🔴)** e por **Setor/Departamento**;
  * Ordenação por Status, Nome, IP, Maior uso de CPU ou Último Sinal;
  * **Tema Escuro / Claro** e **Alertas Sonoros** configuráveis no navegador.

### 📺 2. Modo TV / Totem (`/tv` ou `/totem`)
* Interface exclusiva projetada para **Smart TVs, Monitores de NOC/CPD e Telões** em tela cheia (`F11`).
* Relógio digital central em tempo real, contadores de máquinas ligadas/desligadas e seletor de densidade visual (**Pequeno**, **Médio**, **Grande**) para comportar perfeitamente desde 20 até mais de 100 computadores em uma única tela.
* **Popover Interativo de Hardware:** Ao passar o mouse ou clicar em qualquer micro na TV, exibe as barras de CPU, RAM, Disco, Temperatura, Uptime e botões rápidos para **⚡ Ligar PC (WoL)** ou **🔄 Reiniciar** com modal de confirmação integrado.

### ⚡ 3. Ações Remotas de Energia e Manutenção
* **⚡ Ligar Computador (Wake-on-LAN):** Envia rajadas triplas de *Magic Packets* UDP (portas `7` e `9`) para o broadcast global, para o broadcast de todas as interfaces de rede do servidor e para o broadcast da faixa de IP configurada. Caso o computador ainda não tenha MAC salvo, consulta automaticamente a tabela `arp -a` do servidor.
* **🔄 Reiniciar e ⏻ Desligar Remotamente:** Funciona mesmo que o firewall do Windows no cliente bloqueie conexões de entrada, pois a ordem também é entregue na resposta do próprio *heartbeat* do agente.
* **🛠️ Reconfigurar WoL e Atualizar Agente Remotamente:** Comandos dedicados (`enable_wol` e `update`) enviados pela fila de *heartbeat* + auto-atualização silenciosa a cada ~7 minutos (qualquer melhoria no `agent.ps1` do servidor é absorvida automaticamente por todos os PCs da rede).

### 🔍 4. Varredura Inteligente de Rede e Instalação Remota em Massa
* **Scanner Multi-Camada ([server/scanner.js](file:///c:/Users/Administrador/Desktop/On-pc/server/scanner.js)):**
  1. **Fase 1 (Alta velocidade):** Testa 50 IPs simultaneamente combinando `ping` ICMP + portas TCP `445` (SMB) e `135` (RPC).
  2. **Fase 2 (Tabela ARP):** Lê a tabela ARP local para capturar computadores na mesma sub-rede que tenham firewall bloqueando ping e portas.
  3. **Fase 2b (Reteste calmo):** Revalida portas SMB/RPC com timeout estendido para máquinas mais lentas.
  4. **Fase 3 (Identificação):** Resolve o nome da máquina via **NetBIOS (`nbtstat -A`)** e **DNS Reverso**, cruzando com o banco SQLite para indicar quais micros já possuem o agente ativo e quais ainda não possuem.
* **Deploy Remoto em Massa ([server/deployer.js](file:///c:/Users/Administrador/Desktop/On-pc/server/deployer.js)):**
  * Selecione dezenas de computadores encontrados na varredura, informe o usuário e senha de administrador da rede (usados **apenas em memória** durante a operação e limpos imediatamente) e clique em **🚀 Instalar nos Selecionados**.
  * O servidor instala e inicia o serviço `OnPcAgent` remotamente em paralelo com barra de progresso ao vivo.

### 🖼️ 5. Padronização de Papel de Parede Corporativo
* Faça upload de qualquer imagem (`JPG`, `PNG` ou `WEBP`) direto pelo painel, escolha o enquadramento (**Preencher / Fill**, **Ajustar / Fit** ou **Esticar / Stretch**) com pré-visualização em um mockup de monitor e aplique em **todos os computadores da empresa com 1 clique**.
* O painel acompanha em tempo real quantos computadores da rede já estão sincronizados com a versão atual do papel de parede.

### ⚙️ 6. Troca de Porta do Node, Configuração de Faixa de IP e Autodescoberta de Rede
Ideal para quando o servidor muda de porta, troca de IP ou é levado para **outra rede / filial**:
* **Troca de Porta pelo Painel (`⚙️ Rede / Porta`):** Altere a porta HTTP do servidor Node.js a qualquer momento. O servidor verifica se a nova porta está livre, salva em `data/config.json`, reinicia automaticamente e redireciona o navegador para a nova porta.
* **Seleção de Placa de Rede / IP do Servidor:** Permite modo **Automático** ou fixar uma interface específica em servidores com múltiplas placas de rede.
* **Configuração de Faixa de IP e Reconhecimento Automático dos Agentes (UDP `41234` / `41235`):**
  * Ao configurar a faixa de IP da rede (ou clicar em **🪄 Rede atual** / **📡 Procurar agentes agora**), o servidor anuncia seu endereço atualizado (`ONPC_SERVER|<serverId>|<url>`) para todos os IPs da faixa na porta UDP `41235`.
  * Os computadores com o agente instalado escutam esse anúncio (ou buscam o servidor via broadcast na porta UDP `41234` quando perdem conexão), validam a identidade única do servidor (`serverId`) em `/api/agent/hello`, gravam o novo endereço em `C:\OnPcAgent\server.txt` e voltam a ficar **🟢 Ligados** em segundos — **sem precisar reinstalar o agente em nenhum computador**.

---

## 🏗️ Arquitetura e Fluxo de Funcionamento

```mermaid
flowchart TB
    subgraph LAN["Rede Corporativa (Windows 7, 8, 10, 11 e Server)"]
        PC1["💻 Computador 01\nServiço OnPcAgent (SYSTEM)\nWMI + Win32 API + UDP 41235"]
        PC2["💻 Computador 02\nServiço OnPcAgent (SYSTEM)\nWMI + Win32 API + UDP 41235"]
        PCN["💻 Computador 80+\nServiço OnPcAgent (SYSTEM)\nWMI + Win32 API + UDP 41235"]
    end

    subgraph SRV["Servidor On-PC (Node.js + Express + Socket.io + SQLite WAL)"]
        API["🌐 API REST & Downloads Dinâmicos\n/api/heartbeat | /download/*"]
        DISC["📡 Descoberta Automática UDP\nPorta 41234 (Server) / 41235 (Agentes)"]
        SCAN["🔍 Scanner ICMP + SMB/RPC + ARP + NetBIOS\n& Deployer Remoto SMB (C$ / sc.exe)"]
        DB[("🗄️ SQLite (Modo WAL)\ndata/monitor.db + data/config.json")]
    end

    subgraph UI["Interfaces em Tempo Real (WebSockets)"]
        DASH["🖥️ Painel Administrativo Web\nCards, Tabela, Rede/Porta, Wallpaper, Scan"]
        TV["📺 Modo TV / Totem (/tv)\nNOC / CPD em Tela Cheia"]
    end

    PC1 & PC2 & PCN <-->|"Heartbeat JSON a cada 15s\n+ Comandos e Papel de Parede"| API
    DISC <-->|"Autodescoberta de IP e Porta\n ao trocar de rede"| PC1 & PC2 & PCN
    SCAN -->|"Varredura, Instalação Remota\ne Wake-on-LAN (Magic Packet)"| LAN
    API <--> DB
    API <-->|"Socket.io (Tempo Real)"| DASH & TV
```

---

## 🚀 Como Instalar e Executar o Servidor

### Pré-requisitos no Servidor
* **Windows** (10, 11 ou Windows Server)
* **[Node.js](https://nodejs.org/)** (versão 18 LTS ou superior recomendada)

### Passo a Passo
1. Clone este repositório e instale as dependências:
   ```bash
   git clone https://github.com/jeffersondantas1982/on-pc.git
   cd on-pc
   npm install
   ```
2. Inicie o servidor dando **duplo clique** em:
   ```text
   iniciar-servidor.bat
   ```
   *(Dica: Executar o `iniciar-servidor.bat` como **Administrador** na primeira vez permite que o servidor crie automaticamente as regras de liberação no Firewall do Windows).*
3. Acesse no navegador:
   * **Painel Principal:** `http://localhost:3000` (ou na porta que você configurar)
   * **Modo TV / Totem:** `http://localhost:3000/tv`

---

## 📥 Como Instalar o Agente nos Computadores da Rede

O próprio servidor injeta automaticamente o **IP atual, a Porta atual e o ID único do servidor** em todos os scripts de download abaixo. Basta abrir o botão **📥 Instalar nos Computadores** ou **🔍 Varredura de Rede** no painel e escolher o método mais prático para o seu cenário:

### Método 1: Instalação Remota pelo Próprio Painel (Sem Ir até a Máquina)
1. No painel, clique em **🔍 Varredura de Rede**.
2. Confirme a faixa de IP e clique em **Varrer Rede**.
3. Marque os computadores encontrados que estão `Sem agente`, informe o usuário e senha de administrador da rede e clique em **🚀 Instalar nos Selecionados**.

### Método 2: Instalador em 1 Clique (`.bat`)
* Baixe no painel o arquivo **`install-agent.bat`** (universal) ou **`install-win7.bat`** (otimizado para Windows 7 SP1).
* No computador cliente, clique com o **botão direito** e escolha **"Executar como Administrador"**.

### Método 3: Comando de 1 Linha no PowerShell
Abra o PowerShell como **Administrador** no computador cliente e cole o comando exibido no modal **📥 Instalar nos Computadores** do seu painel:
```powershell
[System.Net.ServicePointManager]::SecurityProtocol = 3072 -bor 768 -bor 192 -bor 48; (New-Object System.Net.WebClient).DownloadString('http://IP_DO_SERVIDOR:PORTA/download/install.ps1') | iex
```
*(Para máquinas Windows 7 SP1, você também pode usar a rota dedicada `/download/install-win7.ps1` ou `/win7`).*

### Método 4: Implantação em Massa via GPO (Active Directory)
* Coloque o `install-agent.bat` baixado do seu servidor em uma pasta compartilhada na rede (ex.: `\\SERVIDOR\NetLogon\`) e vincule em **Configuração do Computador → Diretivas → Configurações do Windows → Scripts (Inicialização/Encerramento) → Inicialização**. Veja o guia detalhado em [agent/deploy-gpo.md](file:///c:/Users/Administrador/Desktop/On-pc/agent/deploy-gpo.md).

---

## 🌐 Como Usar a Troca de Porta e Mudança de Rede / Faixa de IP

1. No topo do painel, clique no botão **⚙️ Rede / Porta**.
2. **Para trocar a porta do Node.js:**
   * Altere o campo **Porta do servidor** (ex.: de `3000` para `8080`) e clique em **💾 Salvar**.
   * O servidor reiniciará automaticamente na nova porta, avisará todos os agentes da rede via UDP e redirecionará seu navegador para o novo endereço.
3. **Para usar em outra rede ou trocar a faixa de IP:**
   * Conecte o servidor na nova rede, abra **⚙️ Rede / Porta** e clique em **🪄 Rede atual** (ou digite o **IP inicial** e **IP final** da nova rede).
   * Clique em **💾 Salvar** ou em **📡 Procurar agentes agora**.
   * Todos os computadores dessa faixa que já tiverem o agente instalado receberão o anúncio UDP na porta `41235`, atualizarão automaticamente seu destino e aparecerão como **🟢 Ligados** no painel em até 15 segundos.

---

## 📂 Estrutura do Projeto

```text
On-pc/
├── iniciar-servidor.bat        # Inicializador do servidor com suporte a reinício automático de porta
├── package.json                # Configurações e dependências (Express, Socket.io, Better-SQLite3)
├── README.md                   # Documentação completa do sistema
│
├── server/                     # Backend Node.js
│   ├── index.js                # Servidor HTTP, WebSockets, API REST e rotas dinâmicas de download
│   ├── config.js               # Persistência de porta, IP, faixa de rede e serverId (data/config.json)
│   ├── discovery.js            # Motor de autodescoberta UDP (servidor <-> agentes nas portas 41234/41235)
│   ├── database.js             # Banco SQLite em modo WAL (computadores, logs de eventos e configurações)
│   ├── monitor.js              # Watchdog de Heartbeat (marca micros sem sinal >45s como desligados)
│   ├── scanner.js              # Scanner multi-camada (Ping ICMP, TCP 445/135, Tabela ARP, NetBIOS e DNS)
│   ├── deployer.js             # Instalador remoto em massa via SMB (C$/IPC$) e Service Control Manager (sc.exe)
│   └── network-utils.js        # Detecção de placas de rede, cálculo de sub-rede/broadcast e Wake-on-LAN
│
├── public/                     # Frontend Web em Tempo Real
│   ├── index.html              # Painel Administrativo Principal
│   ├── tv.html                 # Painel Modo TV / Totem em Tela Cheia
│   ├── css/
│   │   ├── style.css           # Estilos do painel administrativo (Dark / Light Mode)
│   │   └── tv.css              # Estilos otimizados de alto contraste para TVs e Telões
│   └── js/
│       ├── app.js              # Lógica principal, WebSockets, ações remotas e Papel de Parede
│       ├── scan.js             # Controle da Varredura de Rede e Deploy Remoto
│       ├── network.js          # Controle de Porta, IP do Servidor, Faixa de Rede e Descoberta UDP
│       └── tv.js               # Controle do Modo TV / Totem, Popover de métricas e alertas
│
├── agent/                      # Agentes e Instaladores 100% Nativos do Windows
│   ├── agent.ps1               # Agente Universal em PowerShell (Windows 7, 8, 10, 11 e Server)
│   ├── agent-win7.ps1          # Agente Especial dedicado para Windows 7 SP1 (PowerShell 2.0 puro)
│   ├── OnPcService.cs          # Código-fonte C# do Serviço Nativo do Windows (OnPcAgent.exe)
│   ├── OnPcAgent.exe           # Serviço compilado do Windows
│   ├── OnPcAgent-Win7.exe      # Serviço compilado para Windows 7 (.NET 3.5)
│   ├── install.ps1             # Instalador Universal via PowerShell
│   ├── install-win7.ps1        # Instalador dedicado Windows 7 via PowerShell
│   ├── install-agent.bat       # Instalador Universal em 1 clique (.bat)
│   ├── install-win7.bat        # Instalador Windows 7 em 1 clique (.bat)
│   ├── update.ps1              # Atualizador rápido + ativador de Wake-on-LAN
│   ├── uninstall-agent.bat     # Desinstalador completo do agente
│   └── deploy-gpo.md           # Guia de distribuição via Active Directory (GPO)
│
└── data/                       # Dados Persistentes (criados automaticamente em execução)
    ├── monitor.db              # Banco de dados SQLite local
    ├── config.json             # Configuração persistente de porta, IP e faixa de rede
    └── wallpaper.jpg           # Imagem atual do Papel de Parede Corporativo
```

---

## 👨‍💻 Autor e Desenvolvedor

Desenvolvido por **Jefferson Carvalho Dantas**  
🔗 GitHub: [@jeffersondantas1982](https://github.com/jeffersondantas1982)  
📦 Repositório do Projeto: [https://github.com/jeffersondantas1982/on-pc](https://github.com/jeffersondantas1982/on-pc)
