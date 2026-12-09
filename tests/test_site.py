"""The multiplayer server's overview page (site/), published to GitHub Pages."""
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SITE = ROOT / 'site'


class SiteTest(unittest.TestCase):
    def setUp(self):
        self.html = (SITE / 'index.html').read_text(encoding='utf-8')
        self.stats = json.loads((SITE / 'status.json').read_text(encoding='utf-8'))

    def test_sample_stats_are_marked_and_complete(self):
        s = self.stats
        self.assertEqual(s['version'], 1)
        self.assertIs(s['sample'], True, 'the bundled stats must say they are sample data')
        for key in ('updated', 'server', 'season', 'today', 'mayday', 'players', 'feed', 'leaderboard'):
            self.assertIn(key, s)
        for p in s['players']:
            self.assertIn('town', p, 'players are shown by town')
        for key in ('name', 'story', 'latitude', 'longitude', 'radiusKm', 'reward', 'state', 'movesAt'):
            self.assertIn(key, s['mayday'])
        for key in ('week', 'endsAt', 'prizes', 'tracks', 'lastWeek'):
            self.assertIn(key, s['trials'])
        for t in s['trials']['tracks']:
            for key in ('name', 'type', 'km', 'board'):
                self.assertIn(key, t)

    def test_page_reads_every_field_it_needs(self):
        for field in ('players', 'feed', 'leaderboard', 'mayday', 'movesAt', 'nextAt', 'winner', 'deliveries', 'earned', 'truckers',
                      'trials', 'endsAt', 'lastWeek', 'paused'):
            self.assertIn(field, self.html)
        self.assertIn("statsUrls('MadMerick01/trucking-server-stats'", self.html, 'live stats come from the stats repo')
        self.assertIn("'https://raw.githubusercontent.com/' + repo + '/main/status.json'", self.html)
        self.assertIn("'status.json'", self.html, 'with the sample as the fallback')

    def test_server_name_is_shown_without_colour_codes(self):
        script = self.html[self.html.rindex('<script>'):]
        self.assertIn("$('join-name').textContent = plainName(s.server.name)", script)

    def test_player_text_is_never_put_in_as_html(self):
        script = self.html[self.html.rindex('<script>'):]
        self.assertNotIn('innerHTML', script)
        self.assertNotIn('insertAdjacentHTML', script)

    def test_outside_scripts_are_pinned(self):
        for src in re.findall(r'<script src="([^"]+)"', self.html):
            self.assertRegex(src, r'^https://unpkg\.com/[a-z-]+@\d+\.\d+\.\d+/')

    def test_base_radio_plays_only_secure_streams_on_a_press(self):
        self.assertIn('id="radio-card"', self.html)
        self.assertIn('radio-browser.info', self.html)
        self.assertIn('is_https=true', self.html, 'the page is https, so only https streams can play')
        self.assertNotIn('autoplay', self.html, 'nothing plays until the visitor presses Play')
        self.assertIn('RADIO_TURN_MS = 3 * 60000', self.html, 'a new station every 3 minutes')
        self.assertIn('just made a delivery', self.html)
        self.assertIn("'s base", self.html)
        self.assertTrue(all('latitude' in b for b in self.stats.get('bases', [])), 'the sample bases have a place')
        last = [e for e in self.stats.get('feed', []) if e.get('kind') == 'delivery'][0]
        self.assertTrue('latitude' in last and 'longitude' in last and last.get('name'), 'the latest delivery says who and where')

    def test_watch_live_uses_the_relay_and_the_free_embed(self):
        script = self.html[self.html.rindex('<script>'):]
        self.assertIn('id="watch-card"', self.html)
        self.assertIn("stats.live && text(stats.live.url)", script, 'the relay address comes from the server, in the stats')
        self.assertIn("'/watch?id='", script)
        self.assertIn("replace(/^https:/, 'wss:')", script, 'the page is https, so the socket is wss')
        self.assertIn('output=svembed', script, "Google's plain Street View embed, which needs no key")
        self.assertNotIn('maps.googleapis.com', script, 'no Google key on a public page')
        self.assertIn('WATCH_ID.test(text(p.watch))', script, 'only players with a watch id get the button')

    def test_pages_workflow_publishes_the_site(self):
        workflow = (ROOT / '.github' / 'workflows' / 'pages.yml').read_text(encoding='utf-8')
        self.assertIn('path: site', workflow)
        self.assertIn('actions/deploy-pages', workflow)


if __name__ == '__main__':
    unittest.main()

    def test_guest_servers_get_their_own_page_with_madmerick_kept(self):
        script = self.html[self.html.rindex('<script>'):]
        self.assertIn('hammerlane: {', script)
        self.assertIn("statsUrls(g.stats", script, "a guest's page reads its own server's stats")
        self.assertTrue((SITE / 'hammerlane' / 'logo.jpg').exists())
        self.assertTrue((SITE / 'hammerlane' / 'background.jpg').exists(), "HammerLane's page photo is there")
        self.assertIn("classList.add('photo')", script, "a guest's photo goes behind the whole page")
        self.assertIn('ko-fi.com/madmerick', self.html, 'every page keeps the coffee button')
        self.assertIn('!(GUEST && s.sample === true)', script, "the sample never shows MadMerick's name on a guest page")
        workflow = (ROOT / '.github' / 'workflows' / 'pages.yml').read_text(encoding='utf-8')
        self.assertIn('cp site/index.html "$d/index.html"', workflow, "each guest's folder gets the page")
