package zmfengine

import (
	"bufio"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestHeartsRules(t *testing.T) {
	path := filepath.Join(t.TempDir(), "lifesteal.json")
	h := newHearts(path)
	if h.Of("A") != StartHearts {
		t.Fatalf("new players start with %d hearts", StartHearts)
	}
	k, v, out := h.Kill("A", "B")
	if k != 11 || v != 9 || out {
		t.Fatalf("kill moved hearts wrongly: %d %d %v", k, v, out)
	}
	for i := 0; i < 8; i++ {
		h.Kill("A", "B")
	}
	if h.Of("B") != 1 || h.IsEliminated("B") {
		t.Fatalf("B should have 1 heart left, has %d", h.Of("B"))
	}
	if _, v, out = h.Kill("C", "B"); v != 0 || !out || !h.IsEliminated("B") {
		t.Fatal("B should be eliminated at zero hearts")
	}
	if k, _, _ = h.Kill("A", "B"); k != h.Of("A") || h.Of("B") != 0 {
		t.Fatal("killing an eliminated player must not move hearts")
	}
	for i := 0; i < 30; i++ {
		h.Kill("A", "D")
		h.Revive("D", "")
	}
	if h.Of("A") != MaxHearts {
		t.Fatalf("hearts must cap at %d, got %d", MaxHearts, h.Of("A"))
	}
	if h.Revive("A", "") {
		t.Fatal("cannot revive a player who is not eliminated")
	}
	before := h.Of("C")
	if !h.Revive("B", "C") || h.Of("B") != ReviveHearts || h.Of("C") != before-1 || h.IsEliminated("B") {
		t.Fatal("player revive should cost the reviver one heart")
	}
	// The ledger survives a restart.
	h2 := newHearts(path)
	if h2.Of("A") != MaxHearts || h2.Of("B") != ReviveHearts {
		t.Fatal("hearts were not persisted")
	}
}

func drain(e *Engine) []Event {
	var evs []Event
	_ = json.Unmarshal([]byte(e.DrainEvents()), &evs)
	return evs
}

// A peaceful AI player must find a tree, chop it and craft a wooden sword through the real recipes.
func TestAIPlayerGathersWoodAndCraftsSword(t *testing.T) {
	e, err := Start(t.TempDir(), "")
	if err != nil {
		t.Fatal(err)
	}
	defer e.Stop()
	if err := e.AddAIPlayer("Woody", 0); err != nil {
		t.Fatal(err)
	}
	if !e.SetGoal("Woody", "gather") || e.SetGoal("Woody", "fly to the moon") || !e.SetAllies("Woody", "A, B") {
		t.Fatal("goal/ally validation is wrong")
	}
	if pose := e.Pose("Woody"); !strings.Contains(pose, `"name":"Woody"`) {
		t.Fatalf("bad pose: %q", pose)
	}
	blocks := e.Blocks("Woody", 12)
	if strings.Count(blocks, ";") < 300 || !strings.Contains(blocks, ",1;") {
		t.Fatalf("the view should contain visible terrain with grass, got %d blocks", strings.Count(blocks, ";"))
	}
	if !e.Say("Woody", "hello world") {
		t.Fatal("say failed")
	}
	crafted, chatted := false, false
	deadline := time.Now().Add(240 * time.Second)
	for time.Now().Before(deadline) && !crafted {
		time.Sleep(500 * time.Millisecond)
		for _, ev := range drain(e) {
			if ev.Kind == "craft" && ev.Player == "Woody" {
				crafted = true
			}
			if ev.Kind == "chat" && ev.Text == "hello world" {
				chatted = true
			}
		}
	}
	if !chatted {
		t.Fatal("the chat message never reached the world")
	}
	if !crafted {
		t.Fatalf("no sword crafted in time; observation: %s", e.Observe("Woody"))
	}
	if obs := e.Observe("Woody"); !strings.Contains(obs, `"weapon":"wooden_sword"`) {
		t.Fatalf("the sword should be in hand: %s", obs)
	}
}

// Ten AI players on a real world: they must actually fight, and the server must move a heart on the kill.
func TestLifestealSMPWithTenAIPlayers(t *testing.T) {
	dir := t.TempDir()
	e, err := Start(dir, "")
	if err != nil {
		t.Fatal(err)
	}
	defer e.Stop()

	for i := 0; i < MaxAIPlayers; i++ {
		if err := e.AddAIPlayer(fmt.Sprintf("Creator%d", i+1), 1.0); err != nil {
			t.Fatal(err)
		}
	}
	if err := e.AddAIPlayer("OneTooMany", 1); err == nil {
		t.Fatal("the 11th AI player must be refused")
	}
	for i := 0; i < MaxRecordings; i++ {
		if err := e.StartRecording(fmt.Sprintf("Creator%d", i+1)); err != nil {
			t.Fatal(err)
		}
	}
	if err := e.StartRecording("Creator7"); err == nil {
		t.Fatal("the 7th simultaneous recording must be refused")
	}

	var kill, respawn *Event
	deadline := time.Now().Add(150 * time.Second)
	for time.Now().Before(deadline) && (kill == nil || respawn == nil) {
		time.Sleep(500 * time.Millisecond)
		for _, ev := range drain(e) {
			ev := ev
			if ev.Kind == "kill" && kill == nil {
				kill = &ev
			}
			if ev.Kind == "respawn" && respawn == nil {
				respawn = &ev
			}
		}
	}
	if kill == nil {
		t.Fatal("no AI player killed another within the time limit")
	}
	if respawn == nil {
		t.Fatal("the killed AI player never respawned")
	}

	var rows []struct {
		Name   string `json:"name"`
		Hearts int    `json:"hearts"`
		Kills  int    `json:"kills"`
		Deaths int    `json:"deaths"`
	}
	if err := json.Unmarshal([]byte(e.Snapshot()), &rows); err != nil {
		t.Fatal(err)
	}
	total, kills, deaths := 0, 0, 0
	for _, r := range rows {
		total += r.Hearts
		kills += r.Kills
		deaths += r.Deaths
	}
	if len(rows) != MaxAIPlayers || total != MaxAIPlayers*StartHearts {
		t.Fatalf("hearts must be conserved: %d players, %d hearts", len(rows), total)
	}
	if kills == 0 || kills != deaths {
		t.Fatalf("kills %d and deaths %d must match", kills, deaths)
	}
	t.Logf("first kill: %s killed %s; season totals: %d kills", kill.Player, kill.Other, kills)

	e.Stop()
	// Every recording holds real poses and at least one of them holds combat.
	files, _ := filepath.Glob(filepath.Join(dir, "replays", "*", "*.jsonl"))
	if len(files) != MaxRecordings {
		t.Fatalf("expected %d recording files, found %d", MaxRecordings, len(files))
	}
	combat := false
	for _, f := range files {
		fh, err := os.Open(f)
		if err != nil {
			t.Fatal(err)
		}
		poses := 0
		sc := bufio.NewScanner(fh)
		for sc.Scan() {
			var fr Frame
			if err := json.Unmarshal(sc.Bytes(), &fr); err != nil {
				t.Fatalf("bad frame in %s: %v", f, err)
			}
			if fr.Kind == "pose" {
				poses++
			}
			if strings.Contains("attack hurt kill death", fr.Kind) {
				combat = true
			}
		}
		fh.Close()
		if poses < 10 {
			t.Fatalf("%s has only %d pose frames", f, poses)
		}
	}
	if !combat {
		t.Fatal("no recording captured any combat")
	}

	// The season survives a restart: hearts are still there.
	e2, err := Start(dir, "")
	if err != nil {
		t.Fatal(err)
	}
	defer e2.Stop()
	if !strings.Contains(e2.Snapshot(), kill.Player) {
		t.Fatal("season state was lost after restart")
	}
}
