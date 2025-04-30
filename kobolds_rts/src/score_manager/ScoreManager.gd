extends Control

var score = 0
var combo = 0

# Whenever a unit dies, we add the bounty.
func add_bounty(bounty):
	score += bounty
	combo += 1
	print(score)
	print(combo)
