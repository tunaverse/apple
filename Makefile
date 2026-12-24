.PHONY: ios

# What the iOS app carries, in build/ios: Chez, Tuna, its plugins and their libraries. The Mac app needs none of it.
ios:
	engine/build.sh $(TARGETS)

.PHONY: test-ios
test-ios:
	tools/test-ios.sh
