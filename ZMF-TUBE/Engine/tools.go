//go:build tools

package zmfengine

// Keeps gomobile's binding package in go.mod so `gomobile bind` works in CI.
import _ "golang.org/x/mobile/bind"
