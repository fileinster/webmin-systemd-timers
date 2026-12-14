/* Live schedule builder for the systemd-timers edit form.
 * Every change is checked by validate.cgi, which uses the same Perl code
 * as the save, so the preview always matches what will be written. */

var stTimers = {};

function stDebounce(key, fn)
{
if (stTimers[key]) { clearTimeout(stTimers[key]); }
stTimers[key] = setTimeout(fn, 300);
}

function stRowFields(row)
{
var idx = row.getAttribute('data-idx');
var params = [];
var els = row.querySelectorAll('input, select');
for (var i = 0; i < els.length; i++) {
	var el = els[i];
	var m = el.name ? el.name.match(/^cal_([a-z]+)_/) : null;
	if (!m) { continue; }
	if (el.type == 'checkbox' && !el.checked) { continue; }
	params.push(encodeURIComponent(m[1]) + '=' +
		    encodeURIComponent(el.value));
	}
return params.join('&');
}

function stCalendarChanged(el)
{
var row = el.closest('.st-calrow');
if (!row) { return; }
if (el.name && el.name.indexOf('cal_preset_') == 0) {
	var preset = el.value;
	var spans = row.querySelectorAll('[data-for]');
	for (var i = 0; i < spans.length; i++) {
		var f = spans[i].getAttribute('data-for').split(' ');
		spans[i].style.display =
			f.indexOf(preset) >= 0 ? '' : 'none';
		}
	}
stDebounce('cal' + row.getAttribute('data-idx'), function() {
	var preview = row.querySelector('.st-preview');
	fetch(stBase + 'validate.cgi?' + stRowFields(row),
	      { credentials: 'same-origin' })
		.then(function(r) { return r.json(); })
		.then(function(d) { preview.innerHTML = d.html; })
		.catch(function() { });
	});
}

function stAddCalendar()
{
var tmpl = document.getElementById('caltemplate');
var box = document.getElementById('calrows');
var idx = parseInt(box.getAttribute('data-next'), 10);
box.setAttribute('data-next', idx + 1);
var row = tmpl.cloneNode(true);
row.removeAttribute('id');
row.style.display = '';
row.setAttribute('data-idx', idx);
var els = row.querySelectorAll('[name]');
for (var i = 0; i < els.length; i++) {
	els[i].name = els[i].name.replace('__IDX__', idx);
	if (els[i].id) { els[i].id = els[i].id.replace('__IDX__', idx); }
	}
var labels = row.querySelectorAll('label[for]');
for (var i = 0; i < labels.length; i++) {
	labels[i].htmlFor = labels[i].htmlFor.replace('__IDX__', idx);
	}
box.insertBefore(row, tmpl);
stCalendarChanged(row.querySelector('select'));
}

function stRemoveCalendar(btn)
{
var row = btn.closest('.st-calrow');
if (row) { row.parentNode.removeChild(row); }
}

function stCheckSpan(input)
{
var out = document.getElementById('span_' + input.name);
stDebounce('span' + input.name, function() {
	fetch(stBase + 'validate.cgi?span=' + encodeURIComponent(input.value),
	      { credentials: 'same-origin' })
		.then(function(r) { return r.json(); })
		.then(function(d) { if (out) { out.textContent = d.text; } })
		.catch(function() { });
	});
}

function stNameChanged(input)
{
var out = document.getElementById('st-svcname');
if (out) {
	var n = input.value.replace(/^\s+|\s+$/g, '').replace(/\.timer$/, '');
	out.textContent = n || out.getAttribute('data-ph') || 'name';
	}
}
