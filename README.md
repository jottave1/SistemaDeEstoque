# Grupo Real Estoque

Aplicativo para Windows que ajuda a equipe do Grupo Real a controlar o estoque de uniformes. Os dados ficam centralizados no Supabase.

## Instalar

1. Acesse as [versões disponíveis](https://github.com/jottave1/GrupoRealEstoque/releases/latest).
2. Baixe o instalador do Grupo Real Estoque para Windows 10 ou 11 de 64 bits.
3. Execute o instalador, abra o aplicativo e informe a senha de acesso da equipe.

## Usar

- **Estoque atual** — Consulte os saldos e registre entradas e saídas de uniformes.
- **Itens cadastrados e fornecedores** — Mantenha o catálogo e os dados dos fornecedores atualizados.
- **Histórico do estoque** — Selecione uma data para conferir o saldo e as movimentações daquele dia.
- **Estoque Dexco** — Registre os uniformes que já estão na Dexco e gere um relatório em PDF. Ao cadastrar novamente a mesma categoria, tamanho, certificado de aprovação (CA) e fornecedor, o sistema soma a quantidade ao saldo existente.

**Atenção ao excluir um item da Dexco.** A confirmação apaga também o histórico e os anexos desse item na Dexco.

## Tecnologias

A interface usa HTML, CSS e JavaScript. O Electron empacota o aplicativo para Windows e o Supabase armazena os dados compartilhados pela equipe.

## Executar o código-fonte no Windows

1. Instale o Node.js com npm e execute `npm ci` na raiz do projeto.
2. Em um projeto Supabase de desenvolvimento, revise o esquema de `supabase-setup.sql` e as migrações correspondentes aos recursos que pretende usar. Confira as permissões das tabelas e do armazenamento antes de inserir dados.
3. Copie `supabase-config.example.js` para `supabase-config.js` e preencha a URL e a chave publicável do seu projeto.
4. No PowerShell, defina uma senha local para a sessão e inicie o aplicativo.

```powershell
$env:SENHA_LOCAL = Read-Host 'Senha local' -MaskInput
$env:ESTOQUE_PASSWORD_HASH = (node -e "console.log(require('crypto').createHash('sha256').update(process.env.SENHA_LOCAL).digest('hex'))")
Remove-Item Env:SENHA_LOCAL
npm start
```

A senha controla a abertura do aplicativo. As políticas do Supabase controlam o acesso aos dados. A execução local desativa o atualizador automático. A geração de instaladores requer configuração própria de assinatura.
