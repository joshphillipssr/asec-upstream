//go:build !unix

package main

import (
	"fmt"
	"os"
)

func main() {
	fmt.Fprintln(os.Stderr, "asec-exec-wrap requires Unix")
	os.Exit(1)
}
