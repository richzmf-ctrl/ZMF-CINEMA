// Package zmf is the small surface of the ZMF Engine that the iOS app calls. Everything crosses the
// language boundary as strings, numbers and booleans.
package zmf

import "zmfengine"

// Server is one running Lifesteal SMP world.
type Server struct {
	e *zmfengine.Engine
}

// Start opens the season stored in dataDir. listenAddr may be empty (no network) or e.g. "0.0.0.0:19132".
func Start(dataDir string, listenAddr string) (*Server, error) {
	e, err := zmfengine.Start(dataDir, listenAddr)
	if err != nil {
		return nil, err
	}
	return &Server{e: e}, nil
}

func (s *Server) Stop() { s.e.Stop() }

func (s *Server) AddAIPlayer(name string, aggression float64) error {
	return s.e.AddAIPlayer(name, aggression)
}
func (s *Server) RemoveAIPlayer(name string)            { s.e.RemoveAIPlayer(name) }
func (s *Server) StartRecording(name string) error      { return s.e.StartRecording(name) }
func (s *Server) StopRecording(name string)             { s.e.StopRecording(name) }
func (s *Server) Revive(target string, by string) bool  { return s.e.Revive(target, by) }
func (s *Server) SetGoal(name string, goal string) bool { return s.e.SetGoal(name, goal) }
func (s *Server) SetAllies(name string, csv string) bool {
	return s.e.SetAllies(name, csv)
}
func (s *Server) Say(name string, text string) bool { return s.e.Say(name, text) }

// DrainEvents, Snapshot, Pose and Observe return JSON. Blocks returns "x,y,z,class;…".
func (s *Server) DrainEvents() string                   { return s.e.DrainEvents() }
func (s *Server) Snapshot() string                      { return s.e.Snapshot() }
func (s *Server) Pose(name string) string               { return s.e.Pose(name) }
func (s *Server) Observe(name string) string            { return s.e.Observe(name) }
func (s *Server) Blocks(name string, radius int) string { return s.e.Blocks(name, radius) }

// MaxAIPlayers and MaxRecordings are the limits this engine version enforces.
func MaxAIPlayers() int  { return zmfengine.MaxAIPlayers }
func MaxRecordings() int { return zmfengine.MaxRecordings }

// MinecraftVersion is the Bedrock Edition version real clients need to join.
func MinecraftVersion() string { return zmfengine.BedrockVersion() }
