# Guia de Distribuição em Massa para 80+ Computadores (On-PC)

Como você possui cerca de **80 computadores**, instalar manualmente máquina por máquina levaria horas. 
Com as opções abaixo você pode instalar em todos os micros em **poucos minutos**:

---

## 🚀 Opção 1: Via GPO (Active Directory / Windows Server) — *Recomendada*
Se seus 80 computadores estão em um domínio Windows (AD):

1. Compartilhe a pasta `agent` ou coloque os arquivos `agent.ps1` e `install-agent.bat` em um compartilhamento de rede acessível por todos os micros (Ex: `\\SERVIDOR\NetLogon\` ou `\\SERVIDOR\Deploy\`).
2. Abra o **Gerenciamento de Diretiva de Grupo (gpmc.msc)** no seu controlador de domínio.
3. Crie uma nova GPO vinculada à Unidade Organizacional (OU) dos computadores.
4. Navegue até:
   `Configuração do Computador -> Diretivas -> Configurações do Windows -> Scripts (Inicialização/Encerramento) -> Inicialização`.
5. Adicione o arquivo `install-agent.bat` (usando o caminho de rede UNC, ex: `\\SERVIDOR\Deploy\install-agent.bat`).
6. Quando os computadores forem ligados ou reiniciados, o agente será instalado automaticamente como tarefa oculta do sistema (`SYSTEM`), sem qualquer intervenção dos usuários!

---

## ⚡ Opção 2: Comando Rápido de 1 Linha (PowerShell Remoto / Psexec)
Se você tem acesso de administrador aos micros via rede:

Execute no PowerShell (ou via PDQ Deploy / PsExec):
```powershell
irm http://172.17.27.208:3000/download/install.ps1 | iex
```
Isso baixa e instala o agente instantaneamente em segundo plano.

---

## 📁 Opção 3: Pen Drive ou Pasta Compartilhada (Rede Simples sem Domínio)
Se você não tem Active Directory:
1. Coloque o arquivo `install-agent.bat` em uma pasta compartilhada na rede (ex: `\\172.17.27.208\Publico`).
2. Em cada micro, basta abrir o compartilhamento, clicar com o **botão direito em `install-agent.bat`** e selecionar **"Executar como Administrador"**.
3. O script roda em 3 segundos, fecha sozinho e a máquina já aparece verde 🟢 no painel!
