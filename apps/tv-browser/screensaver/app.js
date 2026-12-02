'use strict';

const slidesEl = document.getElementById('slides');
const clockEl = document.getElementById('clock');
const timeEl = document.getElementById('time');
const dateEl = document.getElementById('date');
const messageEl = document.getElementById('message');

let manifest = null;
let order = [];
let position = 0;
let current = null;
let fadeMs = 1500;
let intervalMs = 60000;

function shuffled(count) {
  const list = Array.from({ length: count }, (_, index) => index);
  for (let i = list.length - 1; i > 0; i -= 1) {
    const j = Math.floor(Math.random() * (i + 1));
    [list[i], list[j]] = [list[j], list[i]];
  }
  return list;
}

function makeSlide(photo) {
  const slide = document.createElement('div');
  slide.className = 'slide';

  const img = document.createElement('img');
  img.src = photo.src;
  img.alt = '';

  const caption = document.createElement('div');
  caption.className = 'caption';
  const place = document.createElement('div');
  place.className = 'place';
  place.textContent = photo.place || '';
  const credit = document.createElement('div');
  credit.className = 'credit';
  credit.textContent = photo.credit || '';
  caption.append(place, credit);

  slide.append(img, caption);
  return slide;
}

function preload(src) {
  return new Promise((resolve) => {
    const image = new Image();
    image.onload = () => resolve(true);
    image.onerror = () => resolve(false);
    image.src = src;
  });
}

async function show(index) {
  const photo = manifest.photos[index];
  const slide = makeSlide(photo);
  slidesEl.append(slide);
  await preload(photo.src);
  void slide.offsetWidth;
  slide.classList.add('is-visible');

  if (current) {
    const old = current;
    old.classList.remove('is-visible');
    setTimeout(() => old.remove(), fadeMs + 200);
  }
  current = slide;
}

async function next() {
  if (!manifest || manifest.photos.length === 0) {
    return;
  }
  if (position >= order.length) {
    order = shuffled(manifest.photos.length);
    position = 0;
  }
  const index = order[position];
  position += 1;
  await show(index);
}

function tickClock() {
  if (!manifest || manifest.clock === false) {
    return;
  }
  const now = new Date();
  timeEl.textContent = new Intl.DateTimeFormat('fr-FR', {
    hour: '2-digit',
    minute: '2-digit',
    timeZone: 'Europe/Paris',
  }).format(now);
  const text = new Intl.DateTimeFormat('fr-FR', {
    weekday: 'long',
    day: 'numeric',
    month: 'long',
    timeZone: 'Europe/Paris',
  }).format(now);
  dateEl.textContent = text.charAt(0).toUpperCase() + text.slice(1);
}

function fail(message) {
  messageEl.hidden = false;
  messageEl.textContent = message;
}

async function start() {
  try {
    const response = await fetch('manifest.json', { cache: 'no-store' });
    if (!response.ok) {
      throw new Error(`manifest.json ${response.status}`);
    }
    manifest = await response.json();
  } catch (error) {
    console.error(error);
    fail('Aucune photo publiée.');
    return;
  }

  if (!manifest.photos || manifest.photos.length === 0) {
    fail('Aucune photo publiée.');
    return;
  }

  if (manifest.clock !== false) {
    clockEl.hidden = false;
  }
  fadeMs = Math.max(0, Number(manifest.fade ?? 1.5) * 1000);
  intervalMs = Math.max(5, Number(manifest.interval ?? 60)) * 1000;
  document.documentElement.style.setProperty('--fade', `${fadeMs}ms`);
  document.documentElement.style.setProperty('--interval', `${intervalMs}ms`);

  order = shuffled(manifest.photos.length);
  position = 0;
  await next();

  if (manifest.photos.length > 1) {
    setInterval(next, intervalMs);
  }
  tickClock();
  setInterval(tickClock, 1000);
}

start();
