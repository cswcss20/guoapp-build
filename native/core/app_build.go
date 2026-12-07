package core

import "errors"

var errNativeBuildSource = errors.New("当前版本不包含此站源")

var errNativeDownloadDisabled = errors.New("此站源不支援下載")

// nativeSourceDownloadDisabled 回報站源有冇申報唔准下載
// （manifest download=false）。搵唔到 descriptor 時當容許，
// 由 nativeSourceAvailable 嗰層把關。
func nativeSourceDownloadDisabled(source string) bool {
	descriptor, ok := registeredDescriptor(canonicalProviderSource(source))
	return ok && descriptor.NoDownload
}

func nativeSourceAvailable(source string) bool {
	_, ok := registeredDescriptor(canonicalProviderSource(source))
	return ok
}

func nativeDramaAvailable(drama LibraryDrama) bool {
	source, _, valid := SplitProviderDramaID(drama.ID)
	return valid && nativeSourceAvailable(source) &&
		(drama.Source == "" || canonicalProviderSource(drama.Source) == source)
}

func nativeChapterAvailable(drama LibraryDrama, chapter Chapter) bool {
	if !nativeDramaAvailable(drama) {
		return false
	}
	source, _, _ := SplitProviderDramaID(drama.ID)
	if chapter.Source != "" && canonicalProviderSource(chapter.Source) != source {
		return false
	}
	if chapterSource, _, valid := SplitProviderDramaID(chapter.ID); valid && chapterSource != source {
		return false
	}
	return true
}

func nativeDownloadAvailable(job nativeDownloadJob) bool {
	return nativeChapterAvailable(job.Drama, job.Chapter)
}

func nativeActionSource(input nativeInput) string {
	if input.Source != "" {
		return canonicalProviderSource(input.Source)
	}
	return ""
}

func nativeAuthorizeInput(input nativeInput) error {
	switch input.Action {
	case "recommendations", "cachedRecommendations", "suggestions", "sourceAccount", "authQr", "authQrPoll", "authQrCancel", "libraryItems", "detailAction":
		if !nativeSourceAvailable(nativeActionSource(input)) {
			return errNativeBuildSource
		}
	case "rankings":
		board, found := findRankingBoard(input.Board)
		if !found || !nativeSourceAvailable(board.Source) {
			return errNativeBuildSource
		}
	case "catalog", "cached", "categories", "filters":
		if !nativeSourceAvailable(input.Source) {
			return errNativeBuildSource
		}
	case "cast":
		if input.Command == "play" && !nativeChapterAvailable(input.Drama, input.Chapter) {
			return errNativeBuildSource
		}
	case "cover", "prepareCover", "detail", "seasons", "metadata", "followCheck", "resolve", "preload", "enqueueDownloads", "localPlayback", "libraryWrite", "comicPages", "comicPage", "relatedVersions":
		if !nativeDramaAvailable(input.Drama) {
			return errNativeBuildSource
		}
		if input.Action == "enqueueDownloads" {
			source, _, _ := SplitProviderDramaID(input.Drama.ID)
			if nativeSourceDownloadDisabled(source) {
				return errNativeDownloadDisabled
			}
		}
		if (input.Action == "resolve" || input.Action == "preload") && !nativeChapterAvailable(input.Drama, input.Chapter) {
			return errNativeBuildSource
		}
	}
	return nil
}
