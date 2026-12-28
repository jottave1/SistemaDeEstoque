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
