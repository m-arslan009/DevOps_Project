const form = document.querySelector('#create-form');
const titleInput = document.querySelector('#title');
const list = document.querySelector('#tasks');
const message = document.querySelector('#message');
const version = document.querySelector('#version');

function setMessage(text) {
  message.textContent = text;
}

async function readError(response) {
  try {
    const body = await response.json();
    return body.error || 'Request failed.';
  } catch (_err) {
    return 'Request failed.';
  }
}

async function loadVersion() {
  try {
    const response = await fetch('/api/version');
    if (!response.ok) {
      version.textContent = 'unknown';
      return;
    }
    const body = await response.json();
    version.textContent = body.commit || 'dev';
  } catch (_err) {
    version.textContent = 'unavailable';
  }
}

function render(tasks) {
  list.replaceChildren();
  if (tasks.length === 0) {
    const item = document.createElement('li');
    item.textContent = 'No tasks yet.';
    list.appendChild(item);
    return;
  }

  tasks.forEach((task) => {
    const item = document.createElement('li');
    if (task.done) {
      item.classList.add('done');
    }

    const box = document.createElement('input');
    box.type = 'checkbox';
    box.checked = task.done;
    box.setAttribute('aria-label', 'Mark ' + task.title);
    box.addEventListener('change', () => {
      toggleTask(task).catch((err) => setMessage(err.message));
    });

    const label = document.createElement('span');
    label.textContent = task.title;

    const remove = document.createElement('button');
    remove.type = 'button';
    remove.textContent = 'Remove';
    remove.addEventListener('click', () => {
      deleteTask(task.id).catch((err) => setMessage(err.message));
    });

    item.append(box, label, remove);
    list.appendChild(item);
  });
}

async function loadTasks() {
  const response = await fetch('/api/tasks');
  if (!response.ok) {
    throw new Error(await readError(response));
  }
  render(await response.json());
}

async function toggleTask(task) {
  const response = await fetch('/api/tasks/' + task.id, {
    method: 'PATCH',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ done: !task.done }),
  });
  if (!response.ok) {
    throw new Error(await readError(response));
  }
  setMessage('');
  await loadTasks();
}

async function deleteTask(id) {
  const response = await fetch('/api/tasks/' + id, { method: 'DELETE' });
  if (!response.ok && response.status !== 204) {
    throw new Error(await readError(response));
  }
  setMessage('');
  await loadTasks();
}

form.addEventListener('submit', (event) => {
  event.preventDefault();
  const title = titleInput.value;
  fetch('/api/tasks', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ title }),
  })
    .then(async (response) => {
      if (!response.ok) {
        throw new Error(await readError(response));
      }
      titleInput.value = '';
      setMessage('');
      await loadTasks();
    })
    .catch((err) => setMessage(err.message));
});

loadVersion().catch(() => {
  version.textContent = 'unavailable';
});

loadTasks().catch((err) => setMessage(err.message));
