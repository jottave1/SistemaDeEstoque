(() => {
  const desktop = window.grupoRealDesktop;
  if (!desktop?.getUpdateState) return;
  const button = document.createElement('button');
  button.type = 'button'; button.className = 'desktop-update-button'; button.id = 'desktop-update';
  button.textContent = 'Atualizações';
  document.querySelector('.topbar-right').prepend(button);
  const version = document.createElement('span');
  version.className = 'desktop-app-version';
  document.querySelector('.sidebar').append(version);
  let state = { status: 'idle' };
  let actionPending = false;
  function render(next) {
    state = next;
    const busy = ['checking', 'downloading', 'verifying', 'installing'].includes(next.status);
    const labels = {
      idle: 'Verificar atualização', current: 'Programa atualizado', checking: 'Verificando atualização…',
      downloading: `Baixando atualização · ${Math.floor(next.percent || 0)}%`, verifying: 'Conferindo atualização…',
      ready: 'Atualização pronta — reiniciar', installing: 'Instalando atualização…', error: 'Tentar atualização novamente',
      unavailable: 'Atualizações na versão instalada',
    };
    button.textContent = labels[next.status] || 'Verificar atualização';
    button.disabled = busy || next.status === 'unavailable';
    button.classList.toggle('update-ready', next.status === 'ready');
    button.title = next.status === 'error' ? 'Não foi possível atualizar. Confira a internet e tente novamente. O estoque continua disponível.' : next.status === 'ready' ? `Versão ${next.version} pronta. Você escolhe quando reiniciar.` : `Versão instalada: ${next.currentVersion || ''}. Verifica novas versões do programa.`;
    version.textContent = next.currentVersion ? `Versão ${next.currentVersion}` : '';
    button.setAttribute('aria-label', button.textContent);
  }
  desktop.onUpdateState(render);
  desktop.getUpdateState().then(render).catch(() => { button.hidden = true; });
  button.addEventListener('click', async () => {
    if (actionPending) return;
    if (state.status === 'ready' && [...document.querySelectorAll('.modal-backdrop')].some(modal => !modal.hidden)) {
      window.alert('Conclua ou feche a janela em uso antes de reiniciar para atualizar.'); return;
    }
    actionPending = true;
    try { render(await (state.status === 'ready' ? desktop.installUpdate() : desktop.checkForUpdates())); }
    catch { render({ ...state, status: 'error' }); }
    finally { actionPending = false; }
  });
})();
