// Copyright 2020 The Gitea Authors. All rights reserved.
// SPDX-License-Identifier: MIT

package setting

import "strings"

// Project settings
var (
	Project = struct {
		ProjectBoardBasicKanbanType []string
		ProjectBoardBugTriageType   []string
	}{
		ProjectBoardBasicKanbanType: []string{"To Do", "In Progress", "Done"},
		ProjectBoardBugTriageType:   []string{"Needs Triage", "High Priority", "Low Priority", "Closed"},
	}

	// ProjectHiddenColumns lists project-board column titles that are not rendered.
	// Columns and their cards stay in the database; only the board view is filtered.
	ProjectHiddenColumns []string
)

func loadProjectFrom(rootCfg ConfigProvider) {
	mustMapSetting(rootCfg, "project", &Project)
	ProjectHiddenColumns = rootCfg.Section("project").Key("HIDDEN_COLUMNS").Strings(",")
	for i, title := range ProjectHiddenColumns {
		ProjectHiddenColumns[i] = strings.TrimSpace(title)
	}
}
